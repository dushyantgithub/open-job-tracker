// Synthetic loopback service for the Xcode UI test. No real applicant or provider is used.
import { createServer } from 'node:http';
import { mobileBridge } from '../scripts/mobile-bridge.mjs';

const token = 'a'.repeat(64);
const jobs = [
  {id:'platform',title:'Platform Engineer',company:'Synthetic Company',location:'Remote',workMode:'Remote',region:'US',
    jobUrl:'https://example.invalid/jobs/platform',jobDescription:'Operate a reliable service.\nHiring Manager: Ava Fixture <ava@employer.invalid>',discoverySource:'Company careers',status:'discovered'},
  {id:'data',title:'Data Engineer',company:'Synthetic Company',location:'Boston',jobUrl:'https://example.invalid/jobs/data',status:'discovered'},
];
const requestId = 'fixture-mobile-request';
let phase = 'found';
let receipt = '';
let firstQueued = 0;
const profile = {resumeName:'synthetic.txt',roles:['Platform Engineer'],locations:['US'],sources:['Company careers']};
const preparedAt = new Date(Date.now()-60000).toISOString();
const expiresAt = new Date(Date.now()+3600_000).toISOString();
const description = jobs[0].jobDescription;
const plan = {
  description,
  questions:[{question:'How would you operate a reliable service?',sampleAnswer:'Start with service level objectives.',resumeEvidence:'Operated a service.'}],
  gaps:[{requirement:'Incident response',assessment:'Review procedures.',practice:'Run a mock incident.'}],
  plan:[{session:'Reliability',duration:'30 minutes',tasks:['Draft an SLO'],deliverable:'One SLO and its measurement'}],
};
function json(response,status,body) {
  response.writeHead(status,{'Content-Type':'application/json'}).end(JSON.stringify(body));
}
const tracker = createServer(async (request,response) => {
  if (request.method === 'GET' && request.url === '/api/mobile') {
    if (phase === 'queued' && Date.now()-firstQueued >= 10000) phase = 'ready';
    const waiting = ['queued','ready'].includes(phase);
    const draft = {
      ...jobs[0],status:phase === 'ready' ? 'ready_for_review' : 'preparing',
      ...(phase === 'ready' ? {review:{requestId,method:'saved_draft',mobileAccessible:true,
        handoffUrl:'https://example.invalid/draft/platform',preparedAt,expiresAt,
        instructions:'Open the prepared synthetic form.',uploadedFiles:['synthetic.txt'],summary:'Synthetic draft filled.'}} : {}),
    };
    return json(response,200,{
      found:phase === 'found' ? jobs : [jobs[1]],pending:waiting ? [draft] : [],
      submitted:phase === 'submitted' ? [{...jobs[0],status:'applied',confirmation:receipt,appliedAt:new Date().toISOString()}] : [],
      active:waiting ? {id:requestId,status:phase === 'queued' ? 'queued' : 'acknowledged',purpose:'mobile_prepare',jobIds:['platform']} : null,
      run:{status:phase === 'ready' ? 'awaiting_review' : 'awaiting_worker',message:phase === 'ready' ? 'Draft ready.' : 'Preparation queued.'},
      remaining:2,profile,
    });
  }
  let raw = '';
  for await (const chunk of request) raw += chunk;
  const body = JSON.parse(raw || '{}');
  if (request.url === '/api/mobile' && body.action === 'mobile_prepare') {
    if (JSON.stringify(body.jobIds) !== '["platform"]') return json(response,409,{error:'The fixture expects exactly the visible job.'});
    phase = 'queued';
    firstQueued = Date.now();
    return json(response,200,{request:{id:requestId}});
  }
  if (request.url === '/api/review' && phase === 'ready' && body.confirmedByUser === true && body.confirmation === 'Synthetic employer confirmation A1') {
    phase = 'submitted';
    receipt = body.confirmation;
    return json(response,200,{saved:true});
  }
  if (phase === 'submitted' && request.url === '/api/mobile') {
    if (body.action === 'interview_context') return json(response,200,{job:{description},resume:'Operated a service.'});
    if (body.action === 'read_plan') return json(response,200,{cached:plan});
  }
  return json(response,409,{error:'Unexpected fixture state or action.'});
});
tracker.listen(0,'127.0.0.1',() => {
  mobileBridge({token,tracker:`http://127.0.0.1:${tracker.address().port}`}).listen(8878,'127.0.0.1',() => console.log('Synthetic iOS fixture ready at loopback port 8878.'));
});
