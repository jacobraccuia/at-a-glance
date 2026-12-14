import { prisma } from "../../db/client.js";

export const FEATURE_BUCKET_NAME = "Feature requests";
const FEATURE_BUCKET_COLOR = "#3D6B4F";
const REPO_URL = process.env.FEATURE_REPO_URL?.trim() || "https://github.com/jacobraccuia/at-a-glance";
const REPO = REPO_URL.replace(/^https:\/\/github\.com\//, "").replace(/\.git$/, "").replace(/\/$/, "");
const GITHUB_API = "https://api.github.com";
/** The workflow in .github/workflows that runs Claude Code and opens the pull request. */
const WORKFLOW = "feedback-build.yml";
const NOT_SET = "Saved. The builder starts when FEEDBACK_GITHUB_TOKEN is set on the server.";
const SUGGESTION_ONLY = "Saved as a suggestion. Only approved accounts can build.";

export function looksLikeFeatureRequest(title: string, notes?: string | null): boolean {
  return /\bfeature request\b/i.test(`${title}\n${notes ?? ""}`);
}

export async function ensureFeatureBucket(userId: string) {
  const existing = await prisma.bucket.findFirst({
    where: { userId, archivedAt: null, name: { equals: FEATURE_BUCKET_NAME, mode: "insensitive" } },
  });
  if (existing) return existing;
  return prisma.bucket.create({
    data: {
      userId,
      name: FEATURE_BUCKET_NAME,
      color: FEATURE_BUCKET_COLOR,
      sortOrder: 40,
      isDefault: false,
    },
  });
}

function githubToken(): string | null {
  return process.env.FEEDBACK_GITHUB_TOKEN?.trim() || process.env.GITHUB_TOKEN?.trim() || null;
}

export function builderConfigured(): boolean {
  return Boolean(githubToken());
}

/** Emails allowed to start a build, from FEEDBACK_BUILDERS (comma separated). Empty means nobody. */
function approvedBuilders(): Set<string> {
  return new Set(
    (process.env.FEEDBACK_BUILDERS ?? "")
      .split(",")
      .map((email) => email.trim().toLowerCase())
      .filter(Boolean),
  );
}

/** True when this account may start a Claude build. Everyone else can still leave suggestions. */
export async function canBuild(userId: string): Promise<boolean> {
  const builders = approvedBuilders();
  if (builders.size === 0) return false;
  const user = await prisma.user.findUnique({ where: { id: userId }, select: { email: true } });
  return Boolean(user && builders.has(user.email.toLowerCase()));
}

/** If this task sits in Feature requests, record it and start one Claude build. */
export function noticeFeatureTask(userId: string, taskId: string) {
  void fileFeatureTask(userId, taskId).catch((error) => {
    console.error("feature request failed", taskId, error instanceof Error ? error.message : error);
  });
}

export async function listFeedback(userId: string) {
  const [rows, prefs] = await Promise.all([
    prisma.featureRequest.findMany({
      where: { userId },
      orderBy: { createdAt: "desc" },
      take: 100,
      include: { task: { select: { title: true, notes: true } } },
    }),
    prisma.userPreferences.findUnique({ where: { userId }, select: { timezone: true } }),
  ]);
  return rows.map((row) => present(row, prefs?.timezone));
}

export async function saveFeedback(userId: string, text: string) {
  const title = text.trim().slice(0, 2000);
  if (!title) return null;
  const row = await prisma.featureRequest.create({
    data: { userId, title, status: "stored" },
  });
  if (await getAutoBuild(userId)) {
    const started = await startFeedback(userId, row.id).catch(() => null);
    if (started) return started;
  }
  return present(row);
}

export async function getAutoBuild(userId: string): Promise<boolean> {
  const prefs = await prisma.userPreferences.findUnique({ where: { userId }, select: { autoBuildFeedback: true } });
  return prefs?.autoBuildFeedback ?? false;
}

export async function setAutoBuild(userId: string, on: boolean): Promise<boolean> {
  const prefs = await prisma.userPreferences.upsert({
    where: { userId },
    create: { userId, autoBuildFeedback: on },
    update: { autoBuildFeedback: on },
    select: { autoBuildFeedback: true },
  });
  return prefs.autoBuildFeedback;
}

export async function startFeedback(userId: string, id: string) {
  const row = await prisma.featureRequest.findFirst({
    where: { id, userId },
    include: { task: { select: { title: true, notes: true } } },
  });
  if (!row) return null;
  const title = row.title || row.task?.title || "Feature request";
  if (!(await canBuild(userId))) {
    if (row.status !== "stored" || row.detail === SUGGESTION_ONLY) return present(row);
    const suggestion = await prisma.featureRequest.update({
      where: { id: row.id },
      data: { detail: SUGGESTION_ONLY },
      include: { task: { select: { title: true, notes: true } } },
    });
    return present(suggestion);
  }
  if (!builderConfigured()) {
    if (row.status === "queued" || row.status === "running") return present(row);
    const waiting = await prisma.featureRequest.update({
      where: { id: row.id },
      data: { status: "stored", detail: NOT_SET },
      include: { task: { select: { title: true, notes: true } } },
    });
    return present(waiting);
  }
  // Claim the row in one write so a second tap cannot start a second agent.
  if (!(await claim(row.id))) {
    const current = await prisma.featureRequest.findFirst({
      where: { id: row.id },
      include: { task: { select: { title: true, notes: true } } },
    });
    return current ? present(current) : null;
  }
  // GitHub can take longer than the app waits, so answer now and launch behind.
  void launchAgent(row.id, title, row.task?.notes ?? null).catch((error) => {
    console.error("feedback launch failed", row.id, error instanceof Error ? error.message : error);
  });
  return present({ ...row, status: "queued", detail: null });
}

/** Remove one feedback item. A build that is still running has to finish first. */
export async function deleteFeedback(userId: string, id: string): Promise<"deleted" | "missing" | "busy"> {
  const row = await prisma.featureRequest.findFirst({ where: { id, userId }, select: { id: true, status: true } });
  if (!row) return "missing";
  if (row.status === "queued" || row.status === "running") return "busy";
  const { count } = await prisma.featureRequest.deleteMany({
    where: { id: row.id, userId, status: { notIn: ["queued", "running"] } },
  });
  return count === 1 ? "deleted" : "busy";
}

/** Move a row to queued only if no agent is working on it. True when this call won. */
async function claim(id: string): Promise<boolean> {
  const { count } = await prisma.featureRequest.updateMany({
    where: {
      id,
      OR: [
        { status: "failed" },
        { status: "stored", agentId: null },
      ],
    },
    data: { status: "queued", detail: null, agentId: null, runId: null, prUrl: null, review: null, resolvedAt: null },
  });
  return count === 1;
}

type FeedbackRow = {
  id: string;
  title: string;
  status: string;
  prUrl: string | null;
  detail?: string | null;
  review?: string | null;
  resolvedAt?: Date | null;
  createdAt: Date;
  task?: { title: string; notes?: string | null } | null;
};

/** accent: in progress. attention: waiting on you. success: merged. danger: failed. muted: nothing to do. */
export type FeedbackTone = "accent" | "attention" | "success" | "danger" | "muted";

export function prNumberFrom(prUrl: string | null | undefined): number | null {
  const match = prUrl?.match(/\/pull\/(\d+)/);
  return match ? Number(match[1]) : null;
}

function shortDay(date: Date, timeZone: string): string {
  try {
    return date.toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone });
  } catch {
    return date.toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" });
  }
}

/** The one line the apps show under a feedback item, and its color. */
export function describeFeedback(row: FeedbackRow, timeZone = "UTC"): { statusText: string; tone: FeedbackTone } {
  const number = prNumberFrom(row.prUrl);
  const pr = number ? `PR #${number}` : "Pull request";
  const on = row.resolvedAt ? ` ${shortDay(row.resolvedAt, timeZone)}` : "";
  switch (row.status) {
    case "queued": return { statusText: "Starting", tone: "accent" };
    case "running": return { statusText: "Building", tone: "accent" };
    case "failed": return { statusText: "Failed", tone: "danger" };
    case "ready":
      if (row.review === "needs_you") return { statusText: `${pr} needs you before it can merge`, tone: "attention" };
      if (row.review === "ready_for_you") return { statusText: `${pr} reviewed, ready for you to merge`, tone: "attention" };
      if (row.review === "automatic") return { statusText: `${pr} approved, merging`, tone: "accent" };
      return { statusText: `${pr} open, not merged yet`, tone: "accent" };
    case "merged":
      return {
        statusText: `${row.review === "automatic" ? "Merged automatically" : "Merged"}${on} (${pr})`,
        tone: "success",
      };
    case "closed": return { statusText: `Closed without merging${on} (${pr})`, tone: "muted" };
    default: return { statusText: "Not built yet", tone: "muted" };
  }
}

function present(row: FeedbackRow, timeZone?: string | null) {
  const { statusText, tone } = describeFeedback(row, timeZone || "UTC");
  return {
    id: row.id,
    text: row.title || row.task?.title || "Feature request",
    status: row.status,
    statusText,
    tone,
    prUrl: row.prUrl,
    prNumber: prNumberFrom(row.prUrl),
    review: row.status === "ready" || row.status === "merged" ? row.review ?? null : null,
    resolvedAt: row.resolvedAt ?? null,
    detail: row.status === "failed" || row.status === "stored" ? row.detail ?? null : null,
    createdAt: row.createdAt,
  };
}

export async function fileFeatureTask(userId: string, taskId: string) {
  const task = await prisma.task.findFirst({
    where: { id: taskId, userId },
    include: { bucket: true, featureRequest: true },
  });
  if (!task?.bucket || task.bucket.name.toLowerCase() !== FEATURE_BUCKET_NAME.toLowerCase()) return null;
  const existing = task.featureRequest;
  if (existing && existing.status !== "stored") return existing;

  let row = existing;
  if (!row) {
    try {
      row = await prisma.featureRequest.create({
        data: { userId, taskId, title: task.title, status: "stored" },
      });
    } catch {
      // Another save of the same task created it first.
      return null;
    }
  }
  if (!(await canBuild(userId))) {
    return prisma.featureRequest.update({
      where: { id: row.id },
      data: { status: "stored", detail: SUGGESTION_ONLY },
    });
  }
  if (!builderConfigured()) {
    return prisma.featureRequest.update({
      where: { id: row.id },
      data: { status: "stored", detail: NOT_SET },
    });
  }
  if (!(await claim(row.id))) return null;
  return launchAgent(row.id, task.title, task.notes);
}

function branchFor(id: string) {
  return `claude/feedback-${id}`;
}

function gh(path: string, init: RequestInit = {}) {
  return fetch(`${GITHUB_API}${path}`, {
    ...init,
    signal: AbortSignal.timeout(30_000),
    headers: {
      Accept: "application/vnd.github+json",
      Authorization: `Bearer ${githubToken()}`,
      "X-GitHub-Api-Version": "2022-11-28",
      "User-Agent": "taskr-server",
      ...(init.body ? { "Content-Type": "application/json" } : {}),
    },
  });
}

/** Start the Claude build workflow for one request. The workflow opens the pull request. */
async function launchAgent(id: string, title: string, notes: string | null) {
  const request = [title, notes ? `Detail: ${notes}` : ""].filter(Boolean).join("\n").slice(0, 4000);
  const branch = branchFor(id);

  let response: Response;
  try {
    response = await gh(`/repos/${REPO}/actions/workflows/${WORKFLOW}/dispatches`, {
      method: "POST",
      body: JSON.stringify({
        ref: "main",
        inputs: { request, feedback_id: id },
        return_run_details: true,
      }),
    });
  } catch (error) {
    return prisma.featureRequest.update({
      where: { id },
      data: { status: "failed", detail: `Could not reach GitHub: ${error instanceof Error ? error.message : "no answer"}`.slice(0, 200) },
    });
  }

  const body = await response.json().catch(() => ({})) as {
    workflow_run_id?: number;
    id?: number;
    message?: string;
  };
  if (!response.ok) {
    const message = `GitHub ${response.status}: ${explain(response.status, body.message)}`;
    console.error("feedback build refused", id, message);
    return prisma.featureRequest.update({
      where: { id },
      data: { status: "failed", detail: message.slice(0, 200) },
    });
  }
  const runId = body.workflow_run_id ?? body.id;
  return prisma.featureRequest.update({
    where: { id },
    data: { status: "running", agentId: branch, runId: runId ? String(runId) : null, detail: null },
  });
}

function explain(status: number, said?: string): string {
  if (status === 401) return "the token was refused. Check FEEDBACK_GITHUB_TOKEN.";
  if (status === 403) return "the token can't start workflows. Give it Actions read and write on this repo.";
  if (status === 404) return `no ${WORKFLOW} workflow on main, or the token can't see the repo.`;
  if (status === 422) return said ? `GitHub refused the inputs (${said}).` : "GitHub refused the inputs.";
  return said || "no reason given.";
}

export function startFeatureWatcher() {
  const tick = () => {
    void refreshFeatureRequests().catch((error) => {
      console.error("feature refresh failed", error instanceof Error ? error.message : error);
    });
  };
  tick();
  setInterval(tick, 45_000);
}

export async function refreshFeatureRequests() {
  if (!builderConfigured()) return;
  // A launch that never answered (for example a restart mid-launch) should not say Working forever.
  await prisma.featureRequest.updateMany({
    where: { status: "queued", agentId: null, updatedAt: { lt: new Date(Date.now() - 5 * 60_000) } },
    data: { status: "failed", detail: "The builder didn't start. Try again." },
  });
  // Builds started on Cursor are no longer followed.
  await prisma.featureRequest.updateMany({
    where: { status: { in: ["queued", "running"] }, agentId: { not: null }, NOT: { agentId: { startsWith: "claude/feedback-" } } },
    data: { status: "failed", detail: "This was sent to Cursor, which Taskr no longer uses. Tap Again to build it with Claude." },
  });
  const waiting = await prisma.featureRequest.findMany({
    where: { status: "running", agentId: { startsWith: "claude/feedback-" } },
    take: 10,
    orderBy: { updatedAt: "asc" },
  });
  for (const row of waiting) {
    await refreshOne(row).catch((error) => {
      console.error("feature refresh failed", row.id, error instanceof Error ? error.message : error);
    });
  }
  // A pull request that is open can still be merged or closed. Check the oldest few each tick,
  // plus finished rows from before the merge date was kept.
  const open = await prisma.featureRequest.findMany({
    where: {
      prUrl: { not: null },
      OR: [{ status: "ready" }, { status: { in: ["merged", "closed"] }, resolvedAt: null }],
    },
    take: 10,
    orderBy: { updatedAt: "asc" },
  });
  for (const row of open) {
    await followPullRequest(row).catch((error) => {
      console.error("feature refresh failed", row.id, error instanceof Error ? error.message : error);
    });
  }
}

type PullState = {
  state?: string;
  merged_at?: string | null;
  closed_at?: string | null;
  labels?: Array<{ name?: string } | string>;
};

/** What the Feedback review said, from the label it put on the pull request. */
export function reviewFromLabels(labels: PullState["labels"]): string | null {
  const names = (labels ?? []).map((label) => (typeof label === "string" ? label : label.name ?? "").trim().toLowerCase());
  if (names.includes("feedback: needs you")) return "needs_you";
  if (names.includes("feedback: ready for you")) return "ready_for_you";
  if (names.includes("feedback: merged automatically")) return "automatic";
  return null;
}

/** Where a pull request stands, as a row update. */
export function pullRequestUpdate(pull: PullState): { status: string; review: string | null; resolvedAt: Date | null } {
  const review = reviewFromLabels(pull.labels);
  if (pull.merged_at) return { status: "merged", review, resolvedAt: new Date(pull.merged_at) };
  if (pull.state === "closed") return { status: "closed", review, resolvedAt: pull.closed_at ? new Date(pull.closed_at) : new Date() };
  return { status: "ready", review, resolvedAt: null };
}

/** Keep a row in step with its pull request: open (and what the review said), merged, or closed. */
async function followPullRequest(row: { id: string; prUrl: string | null }) {
  const number = prNumberFrom(row.prUrl);
  if (!number) return;
  const res = await gh(`/repos/${REPO}/pulls/${number}`);
  if (!res.ok) {
    // Touch it so one pull request GitHub won't show can't hold up the rest.
    await prisma.featureRequest.update({ where: { id: row.id }, data: { updatedAt: new Date() } });
    return;
  }
  const next = pullRequestUpdate(await res.json() as PullState);
  // Always write, which also moves updatedAt so the next tick checks others first.
  await prisma.featureRequest.update({
    where: { id: row.id },
    data: { ...next, ...(next.status === "ready" ? {} : { detail: null }) },
  });
}

async function refreshOne(row: { id: string; agentId: string | null; runId: string | null; updatedAt: Date }) {
  const branch = row.agentId!;
  const owner = REPO.split("/")[0];

  // The pull request is the result. Look for it first.
  const prRes = await gh(`/repos/${REPO}/pulls?state=all&head=${encodeURIComponent(`${owner}:${branch}`)}&per_page=1`);
  if (prRes.ok) {
    const pulls = await prRes.json() as Array<{ html_url?: string }>;
    const prUrl = pulls[0]?.html_url;
    if (prUrl) {
      await prisma.featureRequest.update({
        where: { id: row.id },
        data: { status: "ready", prUrl, detail: "A pull request is ready." },
      });
      return;
    }
  }

  if (row.runId) {
    const runRes = await gh(`/repos/${REPO}/actions/runs/${encodeURIComponent(row.runId)}`);
    if (!runRes.ok) return;
    const run = await runRes.json() as { status?: string; conclusion?: string | null; html_url?: string };
    if (run.status !== "completed") {
      await prisma.featureRequest.update({ where: { id: row.id }, data: { updatedAt: new Date() } });
      return;
    }
    // Finished with no pull request.
    const detail = run.conclusion === "success"
      ? "Claude finished without a change to propose."
      : `The build ${run.conclusion ?? "stopped"} before a pull request. The log is in the Actions tab on GitHub.`;
    await prisma.featureRequest.update({
      where: { id: row.id },
      data: { status: "failed", detail },
    });
    return;
  }

  // GitHub didn't give a run id. Give up after two hours with no pull request.
  if (Date.now() - row.updatedAt.getTime() > 2 * 60 * 60_000) {
    await prisma.featureRequest.update({
      where: { id: row.id },
      data: { status: "failed", detail: "No pull request after two hours. Check Actions on GitHub." },
    });
  }
}
