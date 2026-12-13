# Integrations

Meeting follow-through can push new tasks into Taskr. The other sections
below are still planned, with the platform constraints that later phases
have to respect.

## Krisp (native)

Server-side Krisp ingestion, review, and publication live under
`/api/integrations`. Setup, cutover, and retention are in [krisp.md](krisp.md).
Source evidence stays off ordinary tasks. A useful published title such as
“Contact Blackstone” does not grant Talk access to the transcript.

### Default bucket and deadline

Every connection (Krisp, Gmail, Slack) has a default bucket and a default
deadline, set in Settings → Integrations on the phone and Mac and on the web
Integrations page. They are `defaultBucketId` and `defaultDueDays` on
`PATCH /api/integrations/:id`. A task the integration creates goes to that
bucket, or to Work when none is set or the bucket was archived. The deadline is
a date with no time, that many days after the day the task is added in the
account's time zone. No value means no deadline.

## Meeting ingest (legacy)

Codex heartbeat `meeting-task-sweep` writes
`outputs/meeting-follow-through/task-ledger.json`. After validation it runs
`~/.codex/skills/meeting-task-sweep/scripts/push_new_tasks.py` on that file.
Keep this path until the Krisp cutover checklist is done.

- Method and path: `POST /api/ingest/meetings`
- Live host, once this server build is deployed: `https://server-production-1374.up.railway.app/api/ingest/meetings`
- Auth: `Authorization: Bearer <token>`. The server stores only a SHA-256 hash in `IngestToken`. Issue one against the database the phone uses: `npm run ingest-token -- <account-email>` in `server/`. Put the printed value in the macOS keychain as service `app.taskr.ingest`, account `default`. Do not commit it.
- Body: `{ "tasks": [{ "externalId": "MT-001", "title": "...", "notes": "..." }] }`. At most 100. `externalId` must match `MT-` plus digits.
- Effect: each new id becomes an active task in the Krisp connection's default bucket (Work when none is set) with no attention date, and the Krisp default deadline if one is set. With no deadline it sits in Later. The bucket is created if missing. Notes are stored. Title, status, and dates on an existing id are left alone, including a task already completed on the phone.
- Response 200: `{ "results": [{ "externalId": "MT-001", "taskId": "...", "result": "created" | "exists" }] }`. 401 means the token is missing, unknown, or revoked. 400 means the body is invalid. Those are not retried as successes.
- Trigger: the script sends only open `my_actions` ids absent from `taskr-ingest-state.json` next to the ledger. An empty set makes no request. An id is acked only after `created` or `exists`. A timeout, 5xx, or lost body leaves the id unacked. The script retries a 5xx once. A second send of the same id returns `exists`.
- Not sent: `waiting`, `needs_review`, `completed`, dismissed, and anything that is not an open `my_actions` item. Ledger status changes do not update the phone.

## LLM / Assistant (Phase 2+)
- The app must be fully useful with zero AI configured: deterministic
  fallbacks for capture (plain text -> title), completion (exact/fuzzy title
  match with confirmation), and recurrence (explicit form fields).
- An adapter interface (`AssistantProvider`) will be introduced in Phase 2 so
  a real LLM provider (OpenAI, Anthropic, local model, etc.) can be swapped in
  via config/env var without touching call sites. Never fabricate a
  successful AI response if no provider is configured — show deterministic
  mode explicitly in the UI.

## Calendar (Phase 4)
- Read-only, explicit OAuth scopes, user-initiated connect/disconnect.
- Candidate: Google Calendar API and/or Apple EventKit (iOS-local, no OAuth
  needed when running natively) depending on which calendar provider the user
  actually uses. Decision deferred to Phase 4 kickoff.
- Never silently create calendar events. Never assume a free slot means truly
  available (no traffic/travel-time data without a grounded external API).

## Email (Phase 5)
- Supported paths only: user-forwarded email, OS share-sheet capture, or a
  provider OAuth connector (e.g., Gmail API) with explicit, revocable scopes.
- No generic inbox scraping, no credential harvesting, no IMAP password
  storage as a first-class flow.

## Messaging platforms (Instagram DM, Facebook Messenger, iMessage/SMS, Teams)
- **No automatic scanning is planned or promised**, ever, unless a platform
  publishes a compliant, authorized API for this use case. These platforms
  either prohibit this kind of access or require business approval processes
  incompatible with a personal assistant app.
- The only supported path is **manual share-sheet / copy-paste capture** by
  the user, which is always available regardless of platform policy changes.

## Siri / App Intents / Shortcuts (Phase 3)
- iOS-only. Implemented via native App Intents framework once the SwiftUI
  app exists. Requires physical device testing for full verification
  (several Shortcuts/Siri behaviors don't fully work in Simulator).

## ActivityKit Live Activities (Phase 3)
- Not guaranteed to persist indefinitely or auto-start every morning without
  a push trigger or explicit user action (OS-level constraint, not a bug to
  fix later). A widget and/or standard notification fallback is required
  whenever a Live Activity can't legally or reliably run.
