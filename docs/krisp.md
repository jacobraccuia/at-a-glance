# Krisp integration

Taskr can receive Krisp transcript events, extract personal actions, and publish a useful task without granting Talk or search access to the transcript.

## Setup

1. In Taskr Account → Integrations / Meetings, tap **Connect Krisp**.
2. Copy the webhook URL and the secret. The secret is shown once.
3. In Krisp: Settings → Integrations → Webhook → Connect.
4. Paste the Taskr URL.
5. Add request header `Authorization` with value `Bearer <secret>`.
6. Select **Transcript created** (optional: Note generated; both converge on one job).
7. Save, then **Send sample note** in Krisp and confirm Taskr health shows an event.
8. In Krisp API settings, create a **Read** key. Paste it into Taskr. Taskr validates with `GET /me`.
9. Tap **Start drafting from Krisp**. That turns drafting on in review-only mode (no tasks created until you approve).

Use a personal webhook. Krisp’s team webhook can fire for other people’s meetings when access is “Anyone in your Krisp team” or broader.

## Environment

Set on the server (names only; do not commit values):

- `INTEGRATION_CREDENTIAL_KEY` — encryption key for stored Krisp API keys
- `INTEGRATION_MODEL` — OpenAI Responses model id for extraction
- `INTEGRATION_MONTHLY_BUDGET_USD` — soft monthly cap (default 25)
- `INTEGRATION_PER_MEETING_BUDGET_USD` — per-meeting cap (default 1)
- `OPENAI_API_KEY` — existing server key
- `DATABASE_URL` — existing Postgres URL

## What is published

Review shows the exact task text. A useful title such as “Contact Blackstone” can be published. Quotes, attachments, and confidential deal wording stay on the candidate. Talk can read the published task and cannot open the transcript.

## Modes

- `off` — no processing
- `shadow` — extract and store review items; create no tasks; no normal notice
- `live` — requires `legacyWriterRetired`; may publish under policy

Deploying code does not flip live mode or stop the Codex automation.

## Cutover

1. Dry-run ledger import: `npm run import-ledger -- --email <email> --ledger <path> --ack <path> --dry-run`
2. Apply import with `--backup-dir` when ready
3. Connect Krisp, then **Start drafting from Krisp**
4. Compare shadow candidates with the ledger
5. Stop the Codex automation by hand
6. Set `legacyWriterRetired` and switch mode to `live`
7. Monitor failures and retries in Integrations

## Rollback

Set mode back to `shadow`. Keep tasks, external ids, acknowledgments, and user edits. Restart the legacy automation only if you choose to.

## Troubleshooting

- **401 on webhook** — wrong or rotated secret; paste a new Bearer secret in Krisp
- **400 unsupported payload** — capture a real sample; field map is strict until proven
- **409 / waiting_for_content** — Krisp is still processing; the job retries
- **429** — rate limit; backoff is automatic
- **credential_failed** — recreate a Read API key
- **budget_paused** — raise the monthly cap or wait for the next month
- **stuck processing** — lease expiry recovers crashed workers; use Retry on the failed job

## Retention

Raw webhook bodies and full transcripts are not stored. Evidence excerpts stay on candidates until you delete the source. Host backups can outlive a delete.

## Sample webhook fixture

See `server/test/fixtures/krisp-webhook-sample.json`. Replace it with a sanitized real delivery before relying on additional fields.
