import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdtemp, readFile, writeFile, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createServer as reservePort } from 'node:net';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { mobileBridge } from '../scripts/mobile-bridge.mjs';
import { validateInterview } from '../scripts/mobile-interview.mjs';

const root = resolve(import.meta.dirname, '..');
const resume = 'Synthetic backend engineer fixture. Built APIs with Python and PostgreSQL. Worked with product teams to document and ship reliable services.';
const examplePlan = {
  questions: [1, 2, 3, 4].map(n => ({ question: `Practice question ${n}`, sampleAnswer: 'I built APIs with Python and PostgreSQL.', resumeEvidence: 'Built APIs with Python and PostgreSQL.' })),
  gaps: [{ requirement:'Queue operations', assessment:'No resume evidence', practice:'Exercise a queued workload.' }],
  plan: [1, 2, 3].map(n => ({ session:`Session ${n}`, duration:'30 minutes', tasks:['Practice and check evidence'], deliverable:'One reviewed example' })),
};

async function listen(server) {
  await new Promise((resolve, reject) => server.listen(0,'127.0.0.1',resolve).once('error',reject));
  return `http://127.0.0.1:${server.address().port}`;
}
async function close(server) {
  if (server?.listening) await new Promise(resolve => server.close(resolve));
}
async function request(origin, path, body, headers = {}) {
  const response = await fetch(origin + path, {
    method: body === undefined ? 'GET' : 'POST',
    headers: body instanceof FormData ? headers : {'Content-Type':'application/json', ...headers},
    body: body === undefined || body instanceof FormData ? body : JSON.stringify(body),
  });
  return { status:response.status, ...await response.json() };
}

test('mobile bridge and shared D1 enforce discovery, selected drafts and receipt-based submission', { timeout:60000 }, async () => {
  const directory = await mkdtemp(resolve(tmpdir(),'tracker-mobile-test-'));
  const config = JSON.parse(await readFile(resolve(root,'dist/server/wrangler.json'),'utf8'));
  const migrations = resolve(directory,'migrations.json');
  const env = {...process.env, CI:'1', WRANGLER_SEND_METRICS:'false'};
  const wrangler = ['--import','./scripts/sites-env.mjs','./node_modules/wrangler/bin/wrangler.js'];
  let child, bridge, employer;
  try {
    await writeFile(migrations, JSON.stringify({
      name:'mobile-test', compatibility_date:'2026-05-01',
      d1_databases:config.d1_databases.map(binding => ({...binding,migrations_dir:resolve(root,'drizzle')})),
    }));
    const migrated = spawnSync(process.execPath, [...wrangler,'d1','migrations','apply','DB','--local','--config',migrations,'--persist-to',directory], {cwd:root,env,encoding:'utf8'});
    assert.equal(migrated.status,0,migrated.stdout+migrated.stderr);
    const portHolder = reservePort();
    const origin = await listen(portHolder);
    const port = portHolder.address().port;
    await close(portHolder);
    child = spawn(process.execPath, [...wrangler,'dev','--config','dist/server/wrangler.json','--local','--persist-to',directory,'--ip','127.0.0.1','--inspector-port','0','--port',String(port)], {cwd:root,env,stdio:['ignore','pipe','pipe']});
    let logs = '';
    child.stdout.on('data', data => logs += data);
    child.stderr.on('data', data => logs += data);
    const api = (route, body) => request(origin, route, body);
    for (let attempt = 0; attempt < 80; attempt++) {
      if (child.exitCode !== null) throw Error(logs);
      if (await api('/api/data').then(result => Array.isArray(result.jobs), () => false)) break;
      await new Promise(resolve => setTimeout(resolve, 200));
    }
    assert.equal((await api('/api/data')).verifiedTotal,0,logs);
    const token = randomBytes(32).toString('hex');
    const auth = {Authorization:`Bearer ${token}`};
    let generated = 0;
    bridge = mobileBridge({token, tracker:origin, generate: async ({ job, resume:text, roles }) => {
      if (job.description === 'Test provider error handling') throw Error('Synthetic private subprocess details');
      generated++;
      assert.match(job.description, /PostgreSQL/);
      assert.equal(text,resume);
      assert.deepEqual(roles,['Backend Engineer']);
      return validateInterview(examplePlan,text);
    }});
    const endpoint = await listen(bridge);
    const mobile = (route,body) => request(endpoint,route,body,auth);
    assert.equal((await request(endpoint,'/api/mobile')).status,401);
    assert.equal((await request(endpoint,'/api/mobile',undefined,{...auth, Origin:'https://example.invalid'})).status,401);
    for (const path of ['/mcp','/api/data','/api/worker','/api/onboarding/resume']) assert.equal((await mobile(path)).status,404);
    assert.equal((await mobile('/api/mobile',{action:'interview_context',id:'a'})).status,404);

    const form = new FormData();
    form.append('resume',new Blob([resume],{type:'text/plain'}),'synthetic.txt');
    assert.equal((await api('/api/onboarding/resume',form)).status,201);
    const preferences = {submissionMode:'automatic',selectedRoles:['Backend Engineer'],locations:['US'],indiaCities:[],frequency:'manual',batchLimit:2,totalLimit:4};
    assert.equal((await api('/api/onboarding',preferences)).status,200);
    const first = await mobile('/api/mobile',{action:'discover'});
    assert.equal(first.request.purpose,'discover');
    const workerId = 'synthetic-mobile-worker';
    assert.equal((await api('/api/worker',{action:'tick',workerId})).request,null,'old workers may not claim mobile work');
    const tick = () => api('/api/worker',{action:'tick',workerId,mobileProtocol:true});
    const search = await tick();
    const update = (requestId, ...jobs) => api('/api/jobs',{workerId,requestId,jobs});
    const stamp = new Date().toISOString();
    const posting = {company:'Synthetic Employer',region:'US',discoverySource:'Company careers',discoveredAt:stamp,status:'discovered',jobDescription:'Build PostgreSQL APIs for a synthetic employer.',fitSummary:'Matches the synthetic API experience.'};
    const firstJob = {...posting,id:'a',title:'Backend Engineer',location:'New York',jobUrl:'https://example.invalid/jobs/a',discoveryUrl:'https://example.invalid/jobs/a'};
    const duplicate = {...firstJob,id:'a-duplicate',jobUrl:firstJob.jobUrl + '?utm_source=duplicate'};
    const secondJob = {...posting,id:'b',title:'Backend API Engineer',location:'Boston',jobUrl:'https://example.invalid/jobs/b',discoveryUrl:'https://example.invalid/jobs/b'};
    assert.equal((await update(search.request.id,{...firstJob,status:'applied',appliedAt:stamp,confirmation:'fake'})).status,400);
    assert.equal((await update(search.request.id,firstJob,secondJob,duplicate)).status,200);
    const finish = (requestId,status) => api('/api/worker',{action:'finish',workerId,requestId,status});
    assert.equal((await finish(search.request.id,'completed')).status,200);
    let state = await mobile('/api/mobile');
    assert.deepEqual(state.found.map(job => job.location).sort(),['Boston','New York']);
    assert.equal(state.submitted.length,0);
    assert.ok(!JSON.stringify(state).includes(resume));

    const selected = state.found.filter(job => job.location === 'New York').map(job => job.id);
    const queue = {action:'mobile_prepare',jobIds:selected};
    const retries = await Promise.all([mobile('/api/mobile',queue),mobile('/api/mobile',queue)]);
    assert.ok(retries.every(result => result.status === 200),JSON.stringify(retries));
    assert.equal(retries[0].request.id,retries[1].request.id);
    state = await mobile('/api/mobile');
    assert.deepEqual(state.found.map(job => job.id),['b']);
    assert.deepEqual(state.pending.map(job => job.id),selected);
    const draftRun = await tick();
    const requestId = draftRun.request.id;
    assert.deepEqual(draftRun.request.jobIds,selected);
    assert.equal(draftRun.preferences.submissionMode,'manual_review');
    assert.equal((await api('/api/onboarding')).preferences.submissionMode,'automatic');
    assert.equal((await update(requestId,{id:'b',status:'blocked'})).status,400);
    assert.equal((await update(requestId,{id:selected[0],status:'applied',confirmation:'fabricated'})).status,400);

    let submitted = false;
    employer = createServer(async (request,response) => {
      if (request.method === 'GET') {
        response.end('<form method="POST"><input name="name" value="Synthetic Applicant"><button>Submit test application</button></form>');
        return;
      }
      let values = '';
      for await (const chunk of request) values += chunk;
      if (submitted || new URLSearchParams(values).get('name') !== 'Edited Synthetic Applicant') {
        response.writeHead(409).end();
        return;
      }
      submitted = true;
      response.end('Synthetic employer confirmation #A1');
    });
    const employerOrigin = await listen(employer);
    const review = {
      requestId, preparedAt:new Date(Date.now()-1000).toISOString(), expiresAt:new Date(Date.now()+60000).toISOString(),
      method:'saved_draft', handoffUrl:'https://example.invalid/draft/a', mobileAccessible:true,
      instructions:'Open the synthetic saved draft.', summary:'Synthetic form and resume checked.', fieldsComplete:true, uploadsComplete:true, uploadedFiles:['synthetic.txt'],
    };
    const draft = {id:selected[0], status:'ready_for_review',resumeUsed:'synthetic.txt',review};
    assert.equal((await update(requestId,{...draft,review:{...review,uploadsComplete:false}})).status,400);
    assert.equal((await update(requestId,{...draft,review:{...review,mobileAccessible:false}})).status,400);
    assert.equal((await update(requestId,draft)).status,200);
    const premature = {id:selected[0],action:'record_submission',confirmedByUser:true,appliedAt:new Date().toISOString(),confirmation:'Unverified placeholder'};
    assert.equal((await mobile('/api/review',premature)).status,409,'owner must wait for handoff');
    assert.equal((await finish(requestId,'awaiting_review')).status,200);
    assert.equal((await mobile('/api/mobile')).pending[0].review.mobileAccessible,true);
    assert.equal((await mobile('/api/interview',{id:selected[0]})).status,409);
    assert.equal((await mobile('/api/review',{...premature,confirmedByUser:false})).status,400);
    assert.equal(submitted,false,'preparation did not send the form');
    assert.match(await (await fetch(employerOrigin)).text(),/value="Synthetic Applicant"/);
    const confirmation = await (await fetch(employerOrigin,{method:'POST',body:new URLSearchParams({name:'Edited Synthetic Applicant'})})).text();
    const receipt = {...premature,appliedAt:new Date().toISOString(),confirmation};
    const receipts = await Promise.all([mobile('/api/review',receipt),mobile('/api/review',receipt)]);
    assert.ok(receipts.every(result => result.status === 200),JSON.stringify(receipts));
    assert.equal((await api('/api/data')).verifiedTotal,1);
    assert.equal((await mobile('/api/review',{...receipt,confirmation:'Different proof'})).alreadyRecorded,true);
    state = await mobile('/api/mobile');
    assert.equal(state.submitted[0].confirmation,'Synthetic employer confirmation #A1');
    assert.equal(state.pending.length,0);
    assert.deepEqual(state.found.map(job => job.id),['b']);
    assert.equal((await mobile('/api/mobile',queue)).status,409,'posting cannot be queued twice after submission');
    const interview = await mobile('/api/interview',{id:selected[0]});
    assert.equal(interview.questions.length,4);
    assert.equal(interview.gaps.length,1);
    assert.equal(interview.plan.length,3);
    assert.equal((await mobile('/api/interview',{id:selected[0]})).questions.length,4);
    assert.equal(generated,1,'same job and evidence reuses private plan');
    const providerFailure = await mobile('/api/interview',{id:selected[0],description:'Test provider error handling'});
    assert.equal(providerFailure.status,502);
    assert.doesNotMatch(providerFailure.error,/Synthetic private subprocess details/);
    assert.throws(() => validateInterview({...examplePlan,questions:examplePlan.questions.map(q=>({...q,resumeEvidence:'Invented evidence'}))},resume),/could not be verified/);

    assert.equal((await mobile('/api/mobile',{action:'mobile_prepare',jobIds:['b']})).status,200);
    assert.equal((await mobile('/api/pause',{})).status,200);
    state = await mobile('/api/mobile');
    assert.equal(state.pending[0].status,'blocked','pausing queued drafts leaves them retriable');
    assert.equal((await mobile('/api/mobile',{action:'mobile_prepare',jobIds:['b']})).status,200);
    const retry = await tick();
    const retryId = retry.request.id;
    assert.equal((await update(retryId,{
      ...draft,id:'b',review:{...review,requestId:retryId,handoffUrl:'https://example.invalid/draft/b'},
    })).status,200);
    assert.equal((await finish(retryId,'awaiting_review')).status,200);
    assert.equal((await mobile('/api/review',{action:'discard',id:'b'})).status,200);
    state = await mobile('/api/mobile');
    assert.deepEqual(state.discarded.map(job=>job.id),['b']);
    assert.equal(state.submitted.length,1);
    assert.equal(state.pending.length,0);

    const reapply = {action:'mobile_prepare',jobIds:['b']};
    const queuedAgain = await Promise.all([mobile('/api/mobile',reapply),mobile('/api/mobile',reapply)]);
    assert.deepEqual(queuedAgain.map(result => result.status),[200,200]);
    assert.equal(queuedAgain[0].request.id,queuedAgain[1].request.id);
    assert.notEqual(queuedAgain[0].request.id,retryId);
    state = await mobile('/api/mobile');
    assert.deepEqual(state.discarded,[]);
    assert.deepEqual(state.pending.map(job => job.id),['b']);
    assert.equal(state.pending[0].status,'preparing');
    assert.equal(state.pending[0].review,undefined,'reapplying clears the old handoff');
    assert.equal(state.pending[0].reason,undefined);
    assert.equal(state.submitted.length,1);
  } finally {
    await close(bridge);
    await close(employer);
    if (child && child.exitCode === null) {
      child.kill('SIGTERM');
      await new Promise(resolve => child.once('close',resolve));
    }
    await rm(directory,{recursive:true,force:true});
  }
});
