# Deployment and private data

This is a single-owner application. It has no built-in login and does not isolate
multiple users within a database. A source-code license grants permission to use
the code, not access to any person's private job search.

## Required boundary

Run locally on `127.0.0.1` or `localhost`, or place the entire app behind an
owner-only authentication service. Protect HTML pages, uploads, all `/api/*`
routes, `/mcp`, worker endpoints, logs, and database access. Configure that boundary
before adding a resume or exposing a network URL. Same-origin, Origin, Fetch
Metadata, content-type checks, and unguessable URLs are not authentication.

If using a hosting platform's identity headers, trust them only when that
platform strips spoofed incoming headers and enforces the owner's access policy.
This starter does not independently verify such headers. The app does not
implement Sign in with ChatGPT or OAuth. The included MCP endpoint relies on
the hosting platform to authenticate every request; declaring MCP is not an
authentication boundary. Sites-provisioned plugins use Sites-managed access.

## Data stored

The uploaded resume, extracted text, metadata, setup preferences and schedule are
stored in this private copy's D1 database. The dashboard data endpoint does not
return resume contents, but the worker needs access through protected worker APIs.
The ledger contains application facts and confirmation notes. Local worker runs
also save original resume data, text, plans, logs and proofs under `.private/runs/`.

Back up `.wrangler/state/` and `.private/` only to storage you control. Do not add
them, credentials, a real hosting identity, or `.env` files to a public release.
The source archive is built from an allowlist that excludes all runtime data.

## Credentials and worker authority

Use your own Codex login. Do not share login tokens or browser profiles between
people. Optional hosting access credentials belong in a process environment or a
suitable secret store, never the browser bundle, repository, prompt, or logs.

The worker operates on the owner's behalf. Review the preferences and explicit
application authorization before starting it. Do not bypass its normal browser,
filesystem, login, or approval controls. Stop at required facts the owner has not
provided, sensitive or binding actions needing confirmation, and human-only
challenges. Inspect uncertain submissions before retrying to prevent duplicates.

## iPhone companion

The standalone iPhone workspace keeps its resume, profile, drafts, receipts
and prep plans in a protected app directory excluded from device backups.
Public company-board and RSS feed reads send no applicant information. Automatic
portal search sends target roles and locations to Himalayas, HiringCafe and,
if enabled, SerpApi. It keeps
the resume, profile email and contact fields on the iPhone during discovery.
SerpApi keys live in device-only Keychain, expire in Job Tracker after 30 days,
and can be removed in Settings. The phone sends the key only to SerpApi over
HTTPS and rejects redirects. Revoking the key itself is managed by SerpApi.
Users sign in to job portals in their browser with their chosen account. The
browser and the portal manage their session and its lifetime.

The app can fill
identified contact fields and attach the saved resume only when the owner
asks it to on a supported employer form. The employer owns the submission
action. Optional ChatGPT draft assistance sends selected resume excerpts and
the applicable questions through the owner's iPhone app or their own shortcut.
The shortcut receives the prompt through the local clipboard, and a callback
must match the current request. Answers without matching resume evidence are
left blank. AI-use, verification and attestations remain manual.

Hiring-manager outreach drafts use contact details explicitly listed in the
posting and matching resume text on the iPhone. Generating the draft makes
no network request. The iPhone passes the attachment to Mail when the user
opens the composer, or writes it to the destination the user chooses in Files.
Mail handles sending, and the draft action never records a job submission.

AI Reply passes only the highlighted text and reply instructions to the
user’s ChatGPT shortcut. The prompt uses the local expiring clipboard and
the reply must match the current callback ID. The popup offers a copy
button so the user can decide where to paste the reply.

For the optional Mac workspace, keep the desktop tracker and phone bridge bound to loopback. Use trusted HTTPS
over an owner-private network to reach the bridge. Configure the network to allow
only your devices. The bridge checks a random pairing key from macOS Keychain,
limits requests to specific mobile actions, and does not forward pairing headers
or browser cookies to the tracker. The iPhone stores its pairing in
`kSecAttrAccessibleWhenUnlockedThisDeviceOnly` and rejects redirects from the bridge.
Only Debug simulator builds accept loopback HTTP.

Keep the Mac tracker under the same OS user as its worker and bridge. The server
is single owner and users with local access to its loopback port are within its
trust boundary. Codex owns its Keychain authentication. The bridge does not
export it. Interview generation passes the job description and relevant profile
evidence to signed-in Codex and caches the resulting plan in the owner's D1
database. The employer browser uses its own account session independently.

## Reporting issues

For a private copy, report issues to its maintainer through a private channel.
Include a minimal reproduction with fake applicant data. Do not post a resume,
access token, full database, private run logs, or sensitive screenshots publicly.

## MCP exposure

Publishing a Site with the MCP capability creates an owner’s personal plugin; it
does not authorize a public audience. Keep each copy owner-private. MCP tools
expose the resume and preferences at runtime, so do not publicly host `/mcp` or
connect another person’s plugin. Tool declarations expose no applicant data.

Read tools never claim work. claim_batch is an explicit mutation. record_jobs
requires the current request’s worker identity and preserves existing database
limits. The endpoint exposes no arbitrary SQL, URL fetch or generic route proxy.
record_runner_setup records the agent’s assertion, not an independent capability
audit. An installed plugin still does not prove employer browser or upload access.
