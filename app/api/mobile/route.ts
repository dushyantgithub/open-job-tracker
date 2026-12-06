import { interviewContext, mobileState, queueMobile } from "@/lib/mobile";
import { readSetting, writeSetting } from "@/lib/onboarding";
import { InputError } from "@/lib/onboarding-core";
import { authorize, failure, json } from "@/lib/server";

export const dynamic = "force-dynamic";

export async function GET(request: Request) {
  const denied = authorize(request);
  if (denied) return denied;
  try { return json(await mobileState()); }
  catch (error) { return failure(error); }
}

export async function POST(request: Request) {
  const denied = authorize(request);
  if (denied) return denied;
  try {
    const body = await request.json() as { action?: string; jobIds?: unknown; id?: unknown; key?: unknown; plan?: unknown } | null;
    if (body?.action === "discover" || body?.action === "mobile_prepare") {
      return json(await queueMobile(body.action, body.jobIds));
    }
    if (body?.action === "interview_context" && typeof body.id === "string" && body.id.length <= 200) {
      return json(await interviewContext(body.id));
    }
    if ((body?.action === "read_plan" || body?.action === "save_plan") &&
      typeof body.key === "string" && /^[a-f0-9]{64}$/.test(body.key)) {
      const key = `interview:${body.key}`;
      if (body.action === "read_plan") return json({ cached: await readSetting(key) });
      if (!body.plan || JSON.stringify(body.plan).length > 128000) throw new InputError("Invalid interview plan.");
      await writeSetting(key, body.plan);
      return json({ saved: true });
    }
    return json({ error: "Unknown mobile action." }, 400);
  } catch (error) {
    if (error instanceof InputError) return json({ error: error.message }, 409);
    if (error instanceof SyntaxError) return json({ error: "Invalid JSON." }, 400);
    return failure(error);
  }
}
