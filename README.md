# Taskr

An adaptive personal assistant for tracking life's commitments without the
cognitive overhead. See `CURSOR_MASTER_PROMPT.md` for the full product spec
and `docs/` for architecture, data model, implementation plan, integrations,
and privacy documentation.

**Status:** Phase 1 complete. Phase 2: open on **Everything**. Bottom bar is
Today, a center **Talk** mic, and Everything. Account sets the home list
back to Today. A dated task shows its day. A clock shows only when one
was set. A sideways swipe has to be deliberate. Account is the profile icon.
Talk opens Puck. The mic starts immediately. A quiet call hangs up after
20 seconds. A named clock time stays on that day. Midnight means the day
only. A capture with no date goes to **Today**. Saying later stays Later.
The groups are Past, Today, Tomorrow, Upcoming, and Later. Past is first
in the menu. An unfinished day before today sits in Past. Everything hides
Past when it is empty, and hides completed tasks unless the filter is
Completed. Today follows the timezone the phone or Mac is in. A passed
time on that same day shows an Overdue pill beside the date. **Hide work**
drops the Work bucket until you turn it back on.
**Look** (Account): Auto is a sky that moves a little every few minutes,
all day and all night, in the Reso style. Its Sky setting is Always dark
(default), Always light, Day and night, or Match device. Night, Clear,
Warm and Dusk stay put. The sky stops live in `web/src/theme/sky.ts`,
`ios/Taskr/Sky.swift` and `macos/TaskrMac/Sky.swift`; change all three.
The last signed-in account and the last Today and Everything lists stay
on the device. A save older than 5 minutes says Out of date.
Tasks added with no connection stay on the list, are saved on the device,
and are sent when the app next reaches the server. Only adding works
offline; other edits still need a connection.
New follow-ups show as a pending bar. Each integration can send them to
pending or always create them. Gmail and Slack connect the same way once
their app secrets are set. A task can repeat. Done starts closed.
An empty Today widget says something warm. A day you finished says you
finished. A day with nothing on it rotates through a short list of plain lines, changing every 4 hours.
Every account starts with **Main**. It can be renamed and it cannot be archived.
Moving a task into a bucket teaches the next similar capture.
Guest login for phone testing.
The same screens are a native iPhone app in `ios/` (SwiftUI). It talks
to the live API. Siri: Ask Puck, Talk to Puck, and Tell Puck start the call.
Add to Tasker adds a task. Account can bias Puck toward tasks, both, or chat (default both).
See `docs/implementation-plan.md`.

**Live:** https://server-production-1374.up.railway.app

**Prep** sits inside a task's detail (web, iPhone, Mac), right under the
title. **Quick help** or **Full steps** starts it in one tap. It researches
on the server, so you can close the task and come back; the row shows
Prepping, then Prepped. The answer shows in the task: an overview, the
steps (each with **+ Task** to make it its own task next to this one), and
what to check yourself, with options, tips and links under More. + details
takes a zip code, insurer or budget. One summary line goes in the notes as
`Prep: …` and is replaced on the next run. It never claims a provider is in
your insurance network. Server: `PREP_MODEL` (falls back to
`INTEGRATION_MODEL`) and `OPENAI_API_KEY`; optional `PREP_REASONING`.

Meeting follow-through can add tasks with `POST /api/ingest/meetings`.
New items go to **Work** and **Later**. The same `MT-` id does not create a
second task. Krisp lives under Account → Integrations / Meetings: connect,
save a read-only key once, then **Start drafting from Krisp**. Follow-ups
land in review before any task is created. A pending row shows who it is
for, who was in the meeting, and the meeting day. Add puts that follow-up
in **Work** and **Later**, not on Today. Pending groups everything under the meeting
it came from: likely follow-ups first, then **Maybe** (things that might be
your task) and the meeting's notes, each one tap to add. Notes show open;
**Collapse notes** folds them all. **Hide meeting** clears a meeting's maybes
and notes from Pending; notes stay on the meeting. **Re-scan** reads a
meeting again with the current extractor (one extraction's cost) and
refreshes its follow-ups, maybes and notes; things already added are skipped. See `docs/krisp.md`. Legacy
ingest stays until cutover.

**Feedback** is under Account. Say the change in Talk, or write it there.
It stays in that list. Build starts the Feedback build workflow on GitHub,
where Claude Code makes the change and the workflow opens a pull request.
**Build automatically** (on the Feedback screen, off by default) starts the
build as soon as an item is added, including from Talk.
Each item shows where it is: Not built yet, Starting, Building, Failed, or
its pull request by number. An open one says "open, not merged yet", or what
the Feedback review decided ("needs you", "reviewed, ready for you to
merge"). A finished one says Merged (or Merged automatically) or Closed
without merging, with the day. The server checks open pull requests about
every 45 seconds and writes that line, so new wording needs no app update.
Open shows the pull request. A failed item says why under its text. Swipe left on iPhone, or
use the trash button on Mac, to delete an item that is not building.
Setup: repo secret `ANTHROPIC_API_KEY` (or `CLAUDE_CODE_OAUTH_TOKEN`), the
Actions setting that lets workflows create pull requests, and
`FEEDBACK_GITHUB_TOKEN` on the server. Only accounts whose email is in
`FEEDBACK_BUILDERS` (comma separated) can start a build. Anyone else's
Feedback is kept as a suggestion.

Each Feedback pull request then runs **Feedback review**
(`.github/workflows/feedback-review.yml`): the Checks workflow (server tests
against Postgres, web build, iPhone and Mac builds for what changed), then a
read-only Claude review. A script, not Claude, merges it or labels it
`feedback: ready for you` or `feedback: needs you`, with one summary comment.
The repo variable `FEEDBACK_AUTOMERGE` sets what may merge on its own: `off`,
`app` (default: only ios/, macos/, docs), or `all` (server and web too, which
deploys). Database, dependency, auth, integration and workflow changes, large
diffs, failed checks, and anything short of a low-risk approval always wait.
Run it by hand from Actions → Feedback review with a pull request number.

## Prerequisites

- Node.js 20+
- Docker Desktop (for local Postgres)

## Local setup

### 1. Start the database

```bash
docker compose up -d
```

Postgres will be available at `localhost:5433` (not the default 5432, to
avoid colliding with other local Postgres installs).

### 2. Backend (`server/`)

```bash
cd server
npm install
cp .env.example .env
npm run prisma:migrate   # applies migrations, creates schema
npm run seed              # creates demo@example.com / password123 with sample data
npm run dev                # starts API on http://localhost:4100
```

To enable AI-assisted quick capture locally, set `OPENAI_API_KEY` in
`server/.env`. Leave it unset to run fully deterministic (no external
calls) — this is a real, tested fallback path, not a degraded mode.

Run tests (unit + integration, against the real database):

```bash
npm test
```

### 3. Web client (`web/`)

In a second terminal:

```bash
cd web
npm install
cp .env.example .env
npm run dev   # starts on http://localhost:5173
```

Open `http://localhost:5173`, tap **Try as guest** (sample tasks, no account),
or log in with `demo@example.com` / `password123` / register.

### 4. iPhone app (`ios/`)

Same account as the website. Requires Xcode and an iPhone.

```bash
open ios/Taskr.xcodeproj
```

1. In Xcode, select the **Taskr** target → **Signing & Capabilities** → **Team**: your Apple ID. A free personal team works.
2. Plug the phone in. Tap Trust on the phone.
3. Pick that phone as the run destination (not a simulator) and press Run.
4. First launch on the phone: **Settings → General → VPN & Device Management** → trust your developer certificate.
5. Allow the microphone and speech recognition prompts. Talk needs both.
6. Allow notifications if you want the morning nudge. Account sets the time. It stays quiet when Today is empty, or when the app is already open.
7. Add the **Today** widget from the home screen or the lock screen. It shows how many are left and the easiest one. It updates when you open the app, and asks iOS for a fresh pull about every 30 seconds. iOS may wait longer if the phone has been idle.
8. Start a task from its details, or tap **Start that one** on the morning note. That task stays on the Lock Screen until you tap Done or Stop. It does not stay up all day, and it does not start by itself in the morning.

A free Apple ID certificate lasts about 7 days. Run from Xcode again when the phone says the app is no longer trusted. The bundle id is `app.taskr.ios`. Display name is **Taskr**.

Simulator check (no signing):

```bash
xcodebuild -project ios/Taskr.xcodeproj -scheme Taskr \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO build
```

## Mac app

Menu-bar Taskr (`macos/`). Default: menu bar only. **Settings → Show in Dock** (or right-click the menu bar icon) puts the icon in the Dock.
The list, meetings, notifications, and buckets match the phone. Account opens in the main panel (Back), not a popup sheet.

Install the latest local Release build into `/Applications` (this is the path to use day to day):

```bash
./scripts/install-mac.sh
```

Sparkle “Check for Updates” reads `server/desktop/appcast.xml` from the Railway API. Ship a signed zip with:

```bash
# Private key must match SUPublicEDKey in macos/Config/TaskrMac-Info.plist
export SPARKLE_PRIVATE_KEY_FILE=/path/to/ed25519-private-key
./scripts/release-mac.sh
# then commit server/desktop/, push, deploy Railway
```

Without `SPARKLE_PRIVATE_KEY_FILE`, the script still builds the zip and appcast, but Sparkle will reject the update until it is signed.

## Project layout

```
CURSOR_MASTER_PROMPT.md   Full product specification
docs/                      Architecture, data model, plan, integrations, privacy
server/                    Node + TypeScript + Express + Prisma + Postgres API
web/                       React + Vite client (Safari draft; still the easy desktop path)
ios/                       Native SwiftUI iPhone app, same API
macos/                     Native SwiftUI Mac menu-bar app
scripts/                   install-mac.sh, release-mac.sh, …
docker-compose.yml         Local Postgres for development
```

## Notes

- Port 4000 is intentionally avoided (commonly used by other local dev tools
  like Local.app); the API runs on 4100.
- Port 5432 is intentionally avoided for the same reason; Postgres runs on
  5433 locally (see `docker-compose.yml`).
- AI integration (Phase 2 core slice): quick capture is OpenAI-assisted when
  `OPENAI_API_KEY` is set, and purely deterministic otherwise. The model only
  *suggests* structured fields; the server always decides what's actually
  written to the database, and AI-set dates are never marked as explicit
  deadlines.
- Conversational Talk uses GPT-Live (`gpt-live-1.1`) when the key is set.
  Audio goes to OpenAI. The key stays on the server. Typed quick capture
  still works without a live session. Closing the sheet, or 20 seconds of
  silence, ends the call. A named clock time is stored on that day.
- iOS links WebRTC 158.0.0 from `ios/Vendor/WebRTC` (checksum
  `dd26ba28fb9c8dbc82f4be3085e8d112a4e2a4e654e1786a9977a748c24c4912`).
  The xcframework stays local. Fetch the release zip from
  `https://github.com/stasel/WebRTC/releases/download/158.0.0/WebRTC-M158.xcframework.zip`
  and unzip it next to `Package.swift`.
