import { getRawDb } from "@/db";
import { canonicalJobUrl, InputError, type Preferences } from "@/lib/onboarding-core";
import { activeRequest, publicRequest, readSetting, type RequestRow, type ResumeData } from "@/lib/onboarding";
import { readRun } from "@/lib/server";
import { discardedDraftReason, getJobRegion, type Job } from "@/lib/tracker";

interface JobRow { id: string; status: Job["status"]; data: string }

export function isSubmitted(job: Job) {
  return typeof job.appliedAt === "string" && Number.isFinite(Date.parse(job.appliedAt)) && Boolean(job.confirmation?.trim());
}

function posting(job: Job) {
  try { return job.jobUrl ? canonicalJobUrl(job.jobUrl) : undefined; }
  catch { return undefined; }
}

function decode(row: JobRow): Job {
  return { ...JSON.parse(row.data), id: row.id, status: row.status };
}

export async function mobileState() {
  const db = getRawDb();
  const [rows, current, run, preferences, profile] = await Promise.all([
    db.prepare("SELECT id,status,data FROM jobs ORDER BY updated_at DESC").all<JobRow>(),
    activeRequest(), readRun(), readSetting<Preferences>("preferences"),
    db.prepare("SELECT json_extract(data,'$.fileName') name FROM settings WHERE id='resume'").first<{name: string}>(),
  ]);
  const all = rows.results.map(decode);
  const reserved = new Set(current?.job_ids ? JSON.parse(current.job_ids) as string[] : []);
  const used = new Set(all.filter(job => isSubmitted(job) || job.mobilePending || reserved.has(job.id) || job.status === "ready_for_review").map(posting).filter(Boolean));
  const found: Job[] = [], pending: Job[] = [], submitted: Job[] = [];
  for (const job of all) {
    if (isSubmitted(job)) { submitted.push(job); continue; }
    if (job.mobilePending || reserved.has(job.id) || job.status === "ready_for_review") { pending.push(job); continue; }
    const url = posting(job);
    if (!["discovered", "shortlisted"].includes(job.status) || !url || used.has(url)) continue;
    const location = getJobRegion(job);
    if (preferences && location !== "Other" && !preferences.locations.some(region => region === location)) continue;
    used.add(url);
    found.push(job);
  }
  const remaining = Math.max(0, Math.min(preferences?.batchLimit ?? 0, (preferences?.totalLimit ?? 0) - submitted.length));
  return {
    found, pending, submitted, run,
    discarded: all.filter(job => job.status === "skipped" && job.reason === discardedDraftReason),
    active: current ? publicRequest(current) : null,
    remaining,
    profile: { resumeName: profile?.name ?? null, roles: preferences?.selectedRoles ?? [], locations: preferences?.locations ?? [], sources: preferences?.searchPortals ?? [] },
  };
}

export async function queueMobile(purpose: "discover" | "mobile_prepare", rawIds: unknown) {
  if (purpose === "mobile_prepare" && (!Array.isArray(rawIds) || rawIds.length < 1 || rawIds.length > 100 ||
    rawIds.some(id => typeof id !== "string" || !id.trim() || id.length > 200))) {
    throw new InputError("Select between 1 and 100 jobs to prepare.");
  }
  const ids = purpose === "mobile_prepare" ? [...new Set(rawIds as string[])] : [];
  const state = await mobileState();
  const activeIds = state.active?.jobIds || [];
  if (state.active?.purpose === purpose && ids.length === activeIds.length && ids.every(id => activeIds.includes(id))) {
    return { request: state.active, alreadyQueued: true };
  }
  if (state.active) throw new InputError("Finish or pause the current desktop or mobile run first.");
  if (!state.profile.resumeName || !state.profile.roles.length) throw new InputError("Save your resume and search profile in the desktop tracker first.");
  if (ids.length > state.remaining) throw new InputError(`You can prepare up to ${state.remaining} jobs within your current limits.`);
  const submittedPostings = new Set(state.submitted.map(posting).filter(Boolean));
  const blocked = state.pending.filter(job => job.mobilePending && job.status === "blocked" && !submittedPostings.has(posting(job)));
  const pendingPostings = new Set(state.pending.map(posting));
  const discarded = state.discarded.filter(job => {
    const url = posting(job);
    return url && !submittedPostings.has(url) && !pendingPostings.has(url);
  });
  const candidates = new Map([...state.found, ...blocked, ...discarded].map(job => [job.id, job]));
  const selectedPostings = new Set<string>();
  for (const id of ids) {
    const job = candidates.get(id);
    if (!job) throw new InputError("One or more jobs changed. Refresh your list and try again.");
    const url = posting(job);
    if (url && selectedPostings.has(url)) throw new InputError("Select only one draft per posting.");
    if (url) selectedPostings.add(url);
  }

  const db = getRawDb();
  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  const message = purpose === "discover" ? "Job discovery queued. Waiting for your Codex worker." : "Application drafts queued. Waiting for your Codex worker.";
  const count = purpose === "discover" ? Math.max(10, state.remaining) : ids.length;
  const run = { ...state.run, status: "awaiting_worker", target: state.submitted.length + ids.length, message, startedAt: now, nextCheckAt: null };
  const result = await db.batch([
    db.prepare(`INSERT INTO requests(id,count,status,created_at,notes,target,base_total,purpose,job_ids)
      SELECT ?,?,'queued',?,?,?,?,?,? WHERE NOT EXISTS
      (SELECT 1 FROM requests WHERE status IN ('queued','acknowledged','pausing'))
      AND EXISTS (SELECT 1 FROM settings WHERE id='resume')
      AND EXISTS (SELECT 1 FROM settings WHERE id='preferences'
        AND (? = 0 OR (? <= json_extract(data,'$.batchLimit') AND ? +
          (SELECT COUNT(*) FROM jobs WHERE json_extract(data,'$.appliedAt') IS NOT NULL AND length(COALESCE(json_extract(data,'$.confirmation'),''))>0)
          <= json_extract(data,'$.totalLimit'))))
      AND NOT EXISTS (
        SELECT 1 FROM json_each(?) selected LEFT JOIN jobs ON jobs.id=selected.value
        WHERE jobs.id IS NULL OR json_extract(jobs.data,'$.appliedAt') IS NOT NULL
        OR NOT (jobs.status IN ('discovered','shortlisted')
          OR (jobs.status='blocked' AND COALESCE(json_extract(jobs.data,'$.mobilePending'),0)=1)
          OR (jobs.status='skipped' AND COALESCE(json_extract(jobs.data,'$.reason'),'')=?
            AND NOT EXISTS (SELECT 1 FROM submission_keys WHERE canonical_url=json_extract(jobs.data,'$.reviewPostingKey'))))
      ) RETURNING *`).bind(id, count, now, message, run.target, state.submitted.length, purpose, JSON.stringify(ids), ids.length, ids.length, ids.length, JSON.stringify(ids), discardedDraftReason),
    db.prepare(`UPDATE jobs SET status='preparing', data=json_set(json_remove(data,'$.reason','$.review','$.reviewPostingKey'),'$.status','preparing','$.mobilePending',json('true')),updated_at=?
      WHERE id IN (SELECT value FROM json_each(?)) AND EXISTS(SELECT 1 FROM requests WHERE id=?)`).bind(now, JSON.stringify(ids), id),
    db.prepare(`INSERT INTO settings(id,data) SELECT 'schedule',? WHERE EXISTS(SELECT 1 FROM requests WHERE id=?)
      ON CONFLICT(id) DO UPDATE SET data=excluded.data`).bind(JSON.stringify({ enabled: true, paused: false, nextRunAt: null }), id),
    db.prepare(`INSERT INTO settings(id,data) SELECT 'run',? WHERE EXISTS(SELECT 1 FROM requests WHERE id=?)
      ON CONFLICT(id) DO UPDATE SET data=excluded.data`).bind(JSON.stringify(run), id),
  ]);
  const row = result[0].results[0] as RequestRow | undefined;
  if (!row) {
    const queued = await activeRequest();
    if (queued?.purpose === purpose) {
      const requested = publicRequest(queued);
      if (requested.jobIds.length === ids.length && ids.every(id => requested.jobIds.includes(id))) {
        return { request: requested, alreadyQueued: true };
      }
    }
    throw new InputError("The queue or your application limits changed. Refresh and try again.");
  }
  return { request: publicRequest(row), alreadyQueued: false };
}

export async function interviewContext(id: string) {
  const row = await getRawDb().prepare("SELECT id,status,data FROM jobs WHERE id=?").bind(id).first<JobRow>();
  if (!row) throw new InputError("This job could not be found.");
  const job = decode(row);
  if (!isSubmitted(job)) throw new InputError("Interview preparation is available after a submission is recorded.");
  const [resume, preferences] = await Promise.all([readSetting<ResumeData>("resume"), readSetting<Preferences>("preferences")]);
  if (!resume?.text || !preferences) throw new InputError("Save your resume and search profile first.");
  return { job: { title: job.title, company: job.company, description: job.jobDescription, url: job.jobUrl }, resume: resume.text, roles: preferences.selectedRoles, applicantFacts: preferences.applicantFacts };
}
