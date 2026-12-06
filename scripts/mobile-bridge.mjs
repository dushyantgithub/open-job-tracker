import { execFileSync } from 'node:child_process';
import { createHash, timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';
import { userInfo } from 'node:os';
import { pathToFileURL } from 'node:url';
import { generateInterview, InterviewSetupError } from './mobile-interview.mjs';

const digest = value => createHash('sha256').update(value).digest();
const tokenFormat = /^[a-f0-9]{64}$/;
const version = 1;
class RequestError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
function respond(response, status, data) {
  response.writeHead(status, {
    'Content-Type':'application/json', 'Cache-Control':'no-store',
    'X-Content-Type-Options':'nosniff', 'Referrer-Policy':'no-referrer',
  });
  response.end(JSON.stringify(data));
}
async function readBody(request) {
  if (request.headers['content-type']?.split(';')[0] !== 'application/json') throw new RequestError(415, 'Send application/json.');
  const chunks = [];
  let length = 0;
  for await (const chunk of request.iterator({destroyOnReturn:false})) {
    length += chunk.length;
    if (length > 100000) throw new RequestError(413, 'Request is too large.');
    chunks.push(chunk);
  }
  try { return JSON.parse(Buffer.concat(chunks)); }
  catch { throw new RequestError(400, 'Invalid JSON.'); }
}

export function mobileBridge({ token, tracker, generate = generateInterview }) {
  if (!tokenFormat.test(token)) throw Error('The bridge requires a 64-character lowercase hex pairing key.');
  const origin = new URL(tracker);
  if (origin.protocol !== 'http:' || origin.hostname !== '127.0.0.1' || origin.href !== origin.origin + '/') {
    throw Error('The mobile bridge requires the tracker on http://127.0.0.1 with no path.');
  }
  const secret = digest(`Bearer ${token}`);
  let preparing = false;
  async function backend(route, body) {
    const result = await fetch(new URL(route, origin), {
      method: body === undefined ? 'GET' : 'POST', redirect:'error', signal:AbortSignal.timeout(12000),
      headers:{'Content-Type':'application/json'}, body:body === undefined ? undefined : JSON.stringify(body),
    });
    const data = await result.json();
    if (!result.ok) throw new RequestError(result.status, data.error || 'The tracker could not complete this request.');
    return data;
  }

  return createServer({ requestTimeout:20000, headersTimeout:10000 }, async (request, response) => {
    try {
      if (request.headers.origin || !timingSafeEqual(secret, digest(request.headers.authorization || ''))) {
        return respond(response, 401, { error:'The bridge pairing key was not accepted.' });
      }
      if (request.method === 'GET' && request.url === '/api/mobile') {
        return respond(response, 200, { ...await backend('/api/mobile'), version });
      }
      if (request.method !== 'POST' || !['/api/mobile','/api/review','/api/interview','/api/pause'].includes(request.url)) {
        return respond(response, 404, {error:'Unknown mobile route.'});
      }
      const input = await readBody(request);
      if (!input || typeof input !== 'object' || Array.isArray(input)) throw new RequestError(400, 'Use a JSON object.');
      if (request.url === '/api/mobile' && ['discover','mobile_prepare'].includes(input.action)) {
        return respond(response, 200, await backend('/api/mobile', {action:input.action, jobIds:input.jobIds}));
      }
      if (request.url === '/api/review' && ['record_submission','discard'].includes(input.action)) {
        return respond(response, 200, await backend('/api/review', input));
      }
      if (request.url === '/api/pause') {
        return respond(response, 200, await backend('/api/worker', { action:'pause' }));
      }
      if (request.url === '/api/interview') {
        if (typeof input.id !== 'string' || !input.id || input.id.length > 200 ||
          (input.description !== undefined && (typeof input.description !== 'string' || input.description.length > 24000))) {
          throw new RequestError(400, 'Choose a submitted job and provide at most 24,000 characters of job description.');
        }
        const context = await backend('/api/mobile',{action:'interview_context',id:input.id});
        const description = input.description?.trim() || context.job.description?.trim();
        if (!description) throw new RequestError(422, 'Paste the job description from the original posting to generate a grounded plan.');
        context.job.description = description;
        const key = digest(JSON.stringify({id:input.id,context,version})).toString('hex');
        const { cached } = await backend('/api/mobile', {action:'read_plan', key});
        if (cached) return respond(response, 200, cached);
        if (preparing) throw new RequestError(409,'Another interview plan is generating. Try again in a moment.');
        preparing = true;
        try {
          const signal = AbortSignal.timeout(150000);
          const result = { ...await generate(context, signal), description };
          await backend('/api/mobile', {action:'save_plan', key, plan:result});
          return respond(response, 200, result);
        } catch (error) {
          if (error instanceof RequestError) throw error;
          if (error instanceof InterviewSetupError) throw new RequestError(502, error.message);
          if (signal.aborted) throw new RequestError(502, 'Codex timed out. Try again.');
          if (error instanceof SyntaxError || error?.name === 'ZodError') throw new RequestError(502, 'Codex returned an invalid plan. Try again.');
          throw new RequestError(502, 'Codex could not finish the plan. Check your sign-in and usage allowance.');
        } finally { preparing = false; }
      }
      throw new RequestError(404, 'Unknown mobile action.');
    } catch (error) {
      respond(response, error instanceof RequestError ? error.status : 502, {
        error:error instanceof RequestError ? error.message : 'The local tracker is unavailable. Check that it is running and migrated.',
      });
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const tracker = process.env.TRACKER_URL || 'http://127.0.0.1:8787';
  const port = Number(process.env.MOBILE_PORT || 8788);
  try {
    const service = `Open Job Tracker Mobile Bridge ${new URL(tracker).port || 80}`;
    const token = execFileSync('/usr/bin/security', ['find-generic-password','-a',userInfo().username,'-s',service,'-w'], {encoding:'utf8',stdio:['ignore','pipe','ignore']}).trim();
    mobileBridge({token,tracker}).listen(port, '127.0.0.1', () => {
      console.log(`Mobile bridge listening on loopback port ${port}. Use a private HTTPS proxy for your iPhone.`);
    });
  } catch {
    console.error('Could not start the bridge. Check your loopback tracker URL and add the pairing key to macOS Keychain as shown in the README.');
    process.exitCode = 1;
  }
}
