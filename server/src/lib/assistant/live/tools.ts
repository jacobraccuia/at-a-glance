import { createHash, randomUUID } from "node:crypto";
import { prisma } from "../../../db/client.js";
import {
  completeTask,
  createAssistantTask,
  dropTask,
  easyWinsForAssistant,
  listTasksForAssistant,
  reopenTask,
  resolveOwnedTask,
  searchTasksForAssistant,
  setHorizon,
  snoozeTask,
  updateTaskFields,
} from "../../tasks/service.js";
import type { HorizonName } from "../../horizons.js";
import { saveFeedback } from "../../features/requests.js";
import { saveMemories } from "./memory.js";

const MUTATIONS = new Set(["set_preference", "create_task", "file_feature", "update_task", "complete_task", "reopen_task", "reschedule_task", "drop_task"]);
export const MAX_MUTATIONS_PER_DELEGATION = 12;

const dropTokens = new Map<string, { userId: string; taskId: string; expires: number }>();
const callCache = new Map<string, string>();

export function isHypotheticalTitle(title: string): boolean {
  const text = title.trim();
  return /^(maybe|perhaps|someday|one day|i might|i should probably|what if)\b/i.test(text) || /\bsomeday\b/i.test(text);
}

export function issueDropToken(userId: string, taskId: string): string {
  const token = randomUUID();
  dropTokens.set(token, { userId, taskId, expires: Date.now() + 10 * 60 * 1000 });
  return token;
}

export function takeDropToken(userId: string, token: string): string | null {
  const row = dropTokens.get(token);
  dropTokens.delete(token);
  if (!row || row.userId !== userId || row.expires < Date.now()) return null;
  return row.taskId;
}

export function cachedToolResult(callId: string): string | undefined {
  return callCache.get(callId);
}

export function rememberToolResult(callId: string, output: string) {
  callCache.set(callId, output);
  if (callCache.size > 400) {
    const first = callCache.keys().next().value;
    if (first) callCache.delete(first);
  }
}

export function isMutatingTool(name: string): boolean {
  return MUTATIONS.has(name);
}

function obj(args: string): Record<string, unknown> {
  try {
    const parsed = JSON.parse(args) as unknown;
    return parsed && typeof parsed === "object" ? (parsed as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

function str(value: unknown): string | undefined {
  return typeof value === "string" && value.trim() ? value.trim() : undefined;
}

function horizon(value: unknown): Exclude<HorizonName, "past" | "waiting"> | null {
  if (value === "today" || value === "tomorrow" || value === "nextWeek" || value === "later") return value;
  return null;
}

export interface ToolOutcome {
  ok: boolean;
  summary: string;
  changed: boolean;
  confirmation_required?: boolean;
  confirmationToken?: string;
  tasks?: unknown;
  taskId?: string;
  undo?: { kind: string; taskId: string };
}

/** Pass the changed task and its undo through, so the chat can offer one-tap undo. */
function done(result: { summary: string; taskId: string; undo?: { kind: string; taskId: string } }): ToolOutcome {
  return { ok: true, summary: result.summary, changed: true, taskId: result.taskId, undo: result.undo };
}

export async function executeTool(userId: string, name: string, argsJson: string): Promise<ToolOutcome> {
  const args = obj(argsJson);
  try {
    switch (name) {
      case "list_tasks": {
        const result = await listTasksForAssistant(userId, {
          horizon: (horizon(args.horizon) ?? (args.horizon === "all" ? "all" : undefined)) as HorizonName | "all" | undefined,
          bucketName: str(args.bucketName),
          status: str(args.status),
          limit: typeof args.limit === "number" ? args.limit : undefined,
        });
        return { ok: true, summary: result.summary, changed: false, tasks: result.tasks };
      }
      case "search_tasks": {
        const query = str(args.query) ?? "";
        const result = await searchTasksForAssistant(userId, query);
        return { ok: true, summary: result.summary, changed: false, tasks: result.tasks };
      }
      case "get_task": {
        const task = await resolveOwnedTask(userId, str(args.taskId), str(args.query), "any");
        if (!task) return { ok: false, summary: "Couldn't tell which task you meant.", changed: false };
        return {
          ok: true,
          summary: task.title,
          changed: false,
          tasks: [{ id: task.id, title: task.title, status: task.status, notes: task.notes, estimateMinutes: task.estimateMinutes }],
        };
      }
      case "list_done": {
        const since = typeof args.since === "string" ? new Date(args.since) : null;
        const from = since && !Number.isNaN(since.getTime()) ? since : new Date(Date.now() - 7 * 86_400_000);
        const rows = await prisma.task.findMany({
          where: { userId, status: "completed", completedAt: { gte: from } },
          orderBy: { completedAt: "desc" },
          take: 60,
          select: { id: true, title: true, completedAt: true },
        });
        const occurrences = await prisma.taskOccurrence.count({
          where: { task: { userId }, status: "completed", completedAt: { gte: from } },
        });
        return {
          ok: true,
          summary: `${rows.length} tasks finished since ${from.toISOString().slice(0, 10)}, plus ${occurrences} repeating check-offs.`,
          changed: false,
          tasks: rows.map((row) => ({ id: row.id, title: row.title, completedOn: row.completedAt?.toISOString().slice(0, 10) })),
        };
      }
      case "set_preference": {
        const value = str(args.value) ?? "";
        const setting = str(args.setting);
        const data: Record<string, unknown> = {};
        let said = "";
        if (setting === "hide_work") {
          const on = /^(true|yes|on|hide)$/i.test(value);
          data.hideWork = on;
          said = on ? "Work is hidden until you turn it back on." : "Work shows again.";
        } else if (setting === "easy_win_minutes") {
          const asked = Number.parseInt(value, 10);
          if (!(asked > 0)) return { ok: false, summary: "Say a number of minutes: 15, 30, or 45.", changed: false };
          // The apps offer 15, 30, and 45.
          const minutes = [15, 30, 45].reduce((best, option) => (Math.abs(option - asked) < Math.abs(best - asked) ? option : best), 30);
          data.winMinutes = minutes;
          said = `Easy wins now look for about ${minutes} minutes.`;
        } else if (setting === "home_list") {
          if (value !== "today" && value !== "all") return { ok: false, summary: "The home list can be Today or Everything.", changed: false };
          data.home = value;
          said = value === "today" ? "The app opens on Today." : "The app opens on Everything.";
        } else if (setting === "focus") {
          if (value !== "task" && value !== "both" && value !== "chat") return { ok: false, summary: "Focus can be tasks, both, or chat.", changed: false };
          data.assistantFocus = value;
          said = `Focus set to ${value}. It applies from the next conversation.`;
        } else {
          // No switch for this yet: keep it as something they told us, and say so plainly.
          const text = value.slice(0, 280);
          if (text.length < 3) return { ok: false, summary: "Say the preference in a few words.", changed: false };
          await saveMemories(userId, [{ kind: "preference", text, source: "stated" }]);
          return {
            ok: true,
            summary: `Saved as a preference: "${text}". Taskr has no setting that enforces this yet, so it guides how I help rather than changing alerts.`,
            changed: false,
          };
        }
        await prisma.userPreferences.upsert({ where: { userId }, create: { userId, ...data }, update: data });
        return { ok: true, summary: said, changed: true };
      }
      case "list_easy_wins": {
        const minutes = typeof args.minutes === "number" ? args.minutes : 30;
        const result = await easyWinsForAssistant(userId, minutes, str(args.bucketName));
        return { ok: true, summary: result.summary, changed: false, tasks: result.tasks };
      }
      case "create_task": {
        const title = str(args.title) ?? "";
        if (isHypotheticalTitle(title)) {
          return { ok: false, summary: "That sounded like an idea, not a request to add a task.", changed: false };
        }
        const repeat = args.repeat;
        const result = await createAssistantTask(userId, {
          title,
          horizon: horizon(args.horizon),
          bucketName: str(args.bucketName),
          estimateMinutes: typeof args.estimateMinutes === "number" ? args.estimateMinutes : null,
          importance: args.importance === "low" || args.importance === "medium" || args.importance === "high" ? args.importance : null,
          notes: str(args.notes) ?? null,
          repeat: repeat === "daily" || repeat === "weekly" || repeat === "monthly" ? repeat : "none",
          repeatWeekday: typeof args.repeatWeekday === "number" ? args.repeatWeekday : null,
          repeatWeekOfMonth: typeof args.repeatWeekOfMonth === "number" ? args.repeatWeekOfMonth : null,
          repeatMonthday: typeof args.repeatMonthday === "number" ? args.repeatMonthday : null,
          timeMinutes: typeof args.timeMinutes === "number" ? args.timeMinutes : null,
        });
        if (!result.ok) return { ok: false, summary: result.error, changed: false };
        return done({ ...result, undo: { kind: "create", taskId: result.taskId } });
      }
      case "file_feature": {
        const title = str(args.title) ?? "";
        if (!title) return { ok: false, summary: "Feedback needs a few words.", changed: false };
        const detail = str(args.detail);
        const saved = await saveFeedback(userId, detail ? `${title}\n${detail}` : title);
        if (!saved) return { ok: false, summary: "Feedback needs a few words.", changed: false };
        const building = saved.status === "queued" || saved.status === "running";
        return {
          ok: true,
          summary: building
            ? `Saved in Feedback: "${title}". Build automatically is on, so the build has started.`
            : `Saved in Feedback: "${title}". It waits there until you start it.`,
          changed: false,
        };
      }
      case "update_task": {
        const task = await resolveOwnedTask(userId, str(args.taskId), str(args.query), "open");
        if (!task) return { ok: false, summary: "Couldn't tell which task you meant.", changed: false };
        const result = await updateTaskFields(userId, task.id, {
          title: str(args.title),
          notes: args.notes === null ? null : str(args.notes),
          bucketName: str(args.bucketName),
          estimateMinutes: typeof args.estimateMinutes === "number" ? args.estimateMinutes : undefined,
          importance: args.importance === "low" || args.importance === "medium" || args.importance === "high" ? args.importance : undefined,
          waitingOn: args.waitingOn === null ? null : str(args.waitingOn),
        });
        if (!result.ok) return { ok: false, summary: result.error, changed: false };
        return done(result);
      }
      case "complete_task": {
        const task = await resolveOwnedTask(userId, str(args.taskId), str(args.query), "open");
        if (!task) return { ok: false, summary: "Couldn't tell which task you meant.", changed: false };
        const result = await completeTask(userId, task.id, "occurrence");
        if (!result.ok) return { ok: false, summary: result.error, changed: false };
        return done(result);
      }
      case "reopen_task": {
        const task = await resolveOwnedTask(userId, str(args.taskId), str(args.query), "closed");
        if (!task) return { ok: false, summary: "Couldn't tell which task you meant.", changed: false };
        const result = await reopenTask(userId, task.id);
        if (!result.ok) return { ok: false, summary: result.error, changed: false };
        return done(result);
      }
      case "reschedule_task": {
        const task = await resolveOwnedTask(userId, str(args.taskId), str(args.query), "open");
        if (!task) return { ok: false, summary: "Couldn't tell which task you meant.", changed: false };
        const when = horizon(args.horizon);
        if (when) {
          const result = await setHorizon(userId, task.id, when);
          if (!result.ok) return { ok: false, summary: result.error, changed: false };
          return done(result);
        }
        if (typeof args.until === "string") {
          const until = new Date(args.until);
          if (Number.isNaN(until.getTime())) return { ok: false, summary: "That time was not usable.", changed: false };
          const result = await snoozeTask(userId, task.id, until);
          if (!result.ok) return { ok: false, summary: result.error, changed: false };
          return done(result);
        }
        return { ok: false, summary: "Say today, tomorrow, next week, later, or a time.", changed: false };
      }
      case "drop_task": {
        const token = str(args.confirmationToken);
        if (!token) {
          const task = await resolveOwnedTask(userId, str(args.taskId), str(args.query), "open");
          if (!task) return { ok: false, summary: "Couldn't tell which task you meant.", changed: false };
          const issued = issueDropToken(userId, task.id);
          return {
            ok: false,
            confirmation_required: true,
            confirmationToken: issued,
            summary: `Drop "${task.title}"? Wait for a clear yes, then call drop_task again with confirmationToken.`,
            changed: false,
          };
        }
        const taskId = takeDropToken(userId, token);
        if (!taskId) return { ok: false, summary: "That confirmation expired. Ask again before removing anything.", changed: false };
        const result = await dropTask(userId, taskId);
        if (!result.ok) return { ok: false, summary: result.error, changed: false };
        return done(result);
      }
      default:
        return { ok: false, summary: "That action is not available.", changed: false };
    }
  } catch (error) {
    console.error("live tool failed", name, error);
    return { ok: false, summary: "That did not go through.", changed: false };
  }
}

export async function noteToolResult(conversationId: string, outcome: ToolOutcome) {
  if (!outcome.changed && !outcome.confirmation_required) return;
  // system channel = tool ledger, not spoken chat (keeps the transcript readable)
  await prisma.assistantMessage.create({
    data: {
      conversationId,
      role: "assistant",
      channel: "system",
      content: outcome.summary,
      actions: [outcome] as object[],
    },
  });
}

export function safetyId(userId: string): string {
  return createHash("sha256").update(userId).digest("hex").slice(0, 32);
}

const fn = (name: string, description: string, properties: Record<string, unknown>, required: string[] = []) => ({
  type: "function" as const,
  name,
  description,
  parameters: { type: "object", properties, additionalProperties: false, required },
});

export const LIVE_TOOLS = [
  fn("list_tasks", "Read tasks. Use before answering what is on the list.", {
    horizon: { type: "string", enum: ["today", "tomorrow", "nextWeek", "later", "all"] },
    bucketName: { type: "string" },
    status: { type: "string", enum: ["captured", "active", "completed", "dropped"] },
    limit: { type: "integer" },
  }),
  fn("search_tasks", "Find one task by words in the title. Ambiguous results are not a match.", {
    query: { type: "string" },
  }, ["query"]),
  fn("get_task", "Read one task by id or by a title query.", {
    taskId: { type: "string" },
    query: { type: "string" },
  }),
  fn("list_done", "What they actually finished since a date. Use for 'what did I get done this week/month'. Only cite tasks this returns.", {
    since: { type: "string", description: "ISO date, such as the first of the month. Defaults to 7 days ago." },
  }),
  fn("set_preference", "Change a setting when they state one ('hide work', 'open on Today', 'easy wins should be 15 minutes'). Anything without a matching setting, such as 'don't remind me about personal things during work meetings', goes in as other with their words: it is saved, not enforced.", {
    setting: { type: "string", enum: ["hide_work", "easy_win_minutes", "home_list", "focus", "other"] },
    value: { type: "string", description: "hide_work: on or off. easy_win_minutes: 15, 30, or 45. home_list: today or all. focus: task, both, or chat. other: the preference in their words." },
  }, ["setting", "value"]),
  fn("list_easy_wins", "Only when asked for a short window. Tasks with a fitting estimate or effort. A blank estimate is not short.", {
    minutes: { type: "integer" },
    bucketName: { type: "string" },
  }),
  fn("create_task", "Create one task. A list, or 'I have to' / 'I need to', is an order: call this once per item and do not ask permission. Never for a change to the Taskr app itself (use file_feature). Never for a hypothetical or a someday idea. Omit horizon to put it on today.", {
    title: { type: "string" },
    horizon: { type: "string", enum: ["today", "tomorrow", "nextWeek", "later"] },
    bucketName: { type: "string" },
    estimateMinutes: { type: "integer" },
    importance: { type: "string", enum: ["low", "medium", "high"] },
    notes: { type: "string" },
    repeat: { type: "string", enum: ["none", "daily", "weekly", "monthly"] },
    repeatWeekday: { type: "integer", description: "0=Sunday..6=Saturday. The day of a weekly repeat, or the weekday of a monthly '2nd Friday' repeat." },
    repeatWeekOfMonth: { type: "integer", description: "Monthly only: week of the month for repeatWeekday. 2nd is 2, last is -1." },
    repeatMonthday: { type: "integer", description: "Monthly only: day of the month, such as 15 for 'the 15th'." },
    timeMinutes: { type: "integer", description: "Minutes after local midnight. 3pm is 900. Omit when no clock time was named." },
  }, ["title"]),
  fn("file_feature", "Save one change to Taskr in Feedback. Use when they want the app itself to gain an ability, say 'feature request', or say 'the app should'. Do not create a task. Do not start the work.", {
    title: { type: "string" },
    detail: { type: "string" },
  }, ["title"]),
  fn("update_task", "Change title, notes, bucket, estimate, importance, or waitingOn.", {
    taskId: { type: "string" },
    query: { type: "string" },
    title: { type: "string" },
    notes: { type: "string" },
    bucketName: { type: "string" },
    estimateMinutes: { type: "integer" },
    importance: { type: "string", enum: ["low", "medium", "high"] },
    waitingOn: { type: "string" },
  }),
  fn("complete_task", "Mark a task done. Recurring tasks complete the current occurrence only.", {
    taskId: { type: "string" },
    query: { type: "string" },
  }),
  fn("reopen_task", "Reopen a completed or removed task.", {
    taskId: { type: "string" },
    query: { type: "string" },
  }),
  fn("reschedule_task", "Move a task to a horizon or snooze it until a time.", {
    taskId: { type: "string" },
    query: { type: "string" },
    horizon: { type: "string", enum: ["today", "tomorrow", "nextWeek", "later"] },
    until: { type: "string" },
  }),
  fn("drop_task", "Remove a task. First call returns confirmation_required. Second call needs confirmationToken after the person agrees.", {
    taskId: { type: "string" },
    query: { type: "string" },
    confirmationToken: { type: "string" },
  }),
];
