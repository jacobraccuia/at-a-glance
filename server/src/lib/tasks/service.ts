// Shared task writes. HTTP routes and the live assistant both call these.
// The assistant must not claim a change the database did not commit.
import type { Task } from "@prisma/client";
import { prisma } from "../../db/client.js";
import { logTaskEvent } from "../taskEvents.js";
import { ensureDefaultBucket } from "../defaultBucket.js";
import { listBucketLessons, matchLesson, rememberBucketChoice } from "../assistant/bucketLessons.js";
import { learnedEstimate, rememberEstimate } from "../assistant/estimateLessons.js";
import { attachRepeatRule } from "./repeat.js";
import { describeRepeat, specFromFields } from "../repeatPhrase.js";
import {
  addDaysToDateString,
  endOfDayInTimeZone,
  getCurrentDateInTimeZone,
  validTimeZone,
  dateAtMinutes,
  startOfDayInTimeZone,
} from "../timezone.js";
import {
  attentionInstant,
  classifyTask,
  horizonWindows,
  type HorizonName,
} from "../horizons.js";
import { resolveTaskQuery } from "../assistant/resolveTask.js";
import { rankEasyWins, type EasyWin } from "../assistant/easyWins.js";

export interface UndoToken {
  kind: "complete" | "drop" | "snooze" | "reopen";
  taskId: string;
}

export type TaskOp =
  | {
      ok: true;
      summary: string;
      taskId: string;
      taskTitle: string;
      httpBody: unknown;
      undo?: UndoToken;
      changed: boolean;
    }
  | { ok: false; status: number; error: string };

function attentionOn(
  horizon: Exclude<HorizonName, "later" | "past" | "waiting">,
  windows: ReturnType<typeof horizonWindows>,
  tz: string,
  timeMinutes: number | null | undefined
): Date {
  if (timeMinutes == null) return attentionInstant(horizon, windows);
  const day = horizon === "today" ? windows.todayISO : horizon === "tomorrow" ? windows.tomorrowISO : windows.nextWeekStartISO;
  return dateAtMinutes(day, tz, timeMinutes);
}

async function clock(userId: string, zone?: string) {
  const prefs = await prisma.userPreferences.findUnique({ where: { userId } });
  const stored = prefs?.timezone ?? "UTC";
  const tz = zone && validTimeZone(zone) ? zone : stored;
  const weekStartsOn = prefs?.weekStartsOn ?? 0;
  const todayISO = getCurrentDateInTimeZone(tz);
  return { tz, weekStartsOn, todayISO, windows: horizonWindows(todayISO, tz, weekStartsOn) };
}

async function ownedTask(userId: string, taskId: string) {
  return prisma.task.findFirst({ where: { id: taskId, userId } });
}

export async function taskIdsDoneToday(userId: string, tz: string): Promise<Set<string>> {
  const today = getCurrentDateInTimeZone(tz);
  const rows = await prisma.taskOccurrence.findMany({
    where: {
      status: "completed",
      occurrenceDate: { gte: startOfDayInTimeZone(today, tz), lte: endOfDayInTimeZone(today, tz) },
      task: { userId },
    },
    select: { taskId: true },
  });
  return new Set(rows.map((row) => row.taskId));
}

export async function completeTask(
  userId: string,
  taskId: string,
  mode: "refuse-recurring" | "occurrence",
  via = "assistant"
): Promise<TaskOp> {
  const task = await ownedTask(userId, taskId);
  if (!task) return { ok: false, status: 404, error: "Task not found" };
  if (task.recurrenceRuleId) {
    if (mode === "refuse-recurring") {
      return {
        ok: false,
        status: 400,
        error: "Recurring tasks are completed per-occurrence. Use /occurrences/:occurrenceId/complete",
      };
    }
    const { tz, todayISO } = await clock(userId);
    const todayStart = startOfDayInTimeZone(todayISO, tz);
    const todayEnd = endOfDayInTimeZone(todayISO, tz);
    const today = await prisma.taskOccurrence.findFirst({
      where: { taskId: task.id, status: "pending", occurrenceDate: { gte: todayStart, lte: todayEnd } },
      orderBy: { occurrenceDate: "asc" },
    });
    const occurrence =
      today ??
      (await prisma.taskOccurrence.findFirst({
        where: { taskId: task.id, status: "pending" },
        orderBy: { occurrenceDate: "asc" },
      }));
    if (!occurrence) return { ok: false, status: 404, error: "No pending occurrence to complete" };
    const updated = await prisma.taskOccurrence.update({
      where: { id: occurrence.id },
      data: { status: "completed", completedAt: new Date() },
    });
    await logTaskEvent(prisma, {
      taskId: task.id,
      userId,
      type: "completed",
      payload: { via, occurrenceId: occurrence.id },
    });
    return {
      ok: true,
      summary: `Marked today's "${task.title}" done`,
      taskId: task.id,
      taskTitle: task.title,
      httpBody: updated,
      changed: true,
    };
  }
  const updated = await prisma.task.update({
    where: { id: task.id },
    data: { status: "completed", completedAt: new Date() },
  });
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "completed", payload: { via } });
  return {
    ok: true,
    summary: `Marked "${updated.title}" done`,
    taskId: updated.id,
    taskTitle: updated.title,
    httpBody: updated,
    undo: { kind: "complete", taskId: updated.id },
    changed: true,
  };
}

export async function dropTask(userId: string, taskId: string): Promise<TaskOp> {
  const task = await ownedTask(userId, taskId);
  if (!task) return { ok: false, status: 404, error: "Task not found" };
  const updated = await prisma.task.update({
    where: { id: task.id },
    data: { status: "dropped", droppedAt: new Date() },
  });
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "dropped", payload: { via: "assistant" } });
  return {
    ok: true,
    summary: `Removed "${updated.title}"`,
    taskId: updated.id,
    taskTitle: updated.title,
    httpBody: updated,
    undo: { kind: "drop", taskId: updated.id },
    changed: true,
  };
}

export async function archiveTask(userId: string, taskId: string): Promise<TaskOp> {
  const task = await ownedTask(userId, taskId);
  if (!task) return { ok: false, status: 404, error: "Task not found" };
  const updated = await prisma.task.update({
    where: { id: task.id },
    data: { archivedAt: new Date() },
  });
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "archived", payload: { via: "board" } });
  return {
    ok: true,
    summary: `Archived "${updated.title}"`,
    taskId: updated.id,
    taskTitle: updated.title,
    httpBody: updated,
    undo: { kind: "drop", taskId: updated.id },
    changed: true,
  };
}

export async function reopenTask(userId: string, taskId: string): Promise<TaskOp> {
  const task = await ownedTask(userId, taskId);
  if (!task) return { ok: false, status: 404, error: "Task not found" };
  const updated = await prisma.task.update({
    where: { id: task.id },
    data: { status: "active", droppedAt: null, completedAt: null, archivedAt: null },
  });
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "reopened", payload: { via: "assistant" } });
  return {
    ok: true,
    summary: `Reopened "${updated.title}"`,
    taskId: updated.id,
    taskTitle: updated.title,
    httpBody: updated,
    undo: { kind: "reopen", taskId: updated.id },
    changed: true,
  };
}

export async function setHorizon(
  userId: string,
  taskId: string,
  horizon: Exclude<HorizonName, "past">,
  zone?: string
): Promise<TaskOp> {
  const task = await ownedTask(userId, taskId);
  if (!task) return { ok: false, status: 404, error: "Task not found" };
  const { windows } = await clock(userId, zone);
  // Waiting keeps its dates and just marks the task as out of my hands.
  // Any other place means it is back in my hands, so the note is cleared.
  const data =
    horizon === "waiting"
      ? { waitingOn: task.waitingOn?.trim() ? task.waitingOn : "Someone else", snoozedUntil: null }
      : horizon === "later"
        ? { status: task.hardDeadline ? ("active" as const) : ("captured" as const), attentionDate: null, snoozedUntil: null, waitingOn: null }
        : { status: "active" as const, attentionDate: attentionInstant(horizon, windows), snoozedUntil: null, waitingOn: null };
  const updated = await prisma.task.update({ where: { id: task.id }, data });
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "updated", payload: { horizon, via: "assistant" } });
  const place = classifyTask(updated, windows);
  return {
    ok: true,
    summary: `Moved "${updated.title}" to ${place}`,
    taskId: updated.id,
    taskTitle: updated.title,
    httpBody: { ...updated, horizon: place },
    changed: true,
  };
}

export async function snoozeTask(userId: string, taskId: string, until: Date): Promise<TaskOp> {
  const task = await ownedTask(userId, taskId);
  if (!task) return { ok: false, status: 404, error: "Task not found" };
  const updated = await prisma.task.update({
    where: { id: task.id },
    data: { snoozedUntil: until },
  });
  await logTaskEvent(prisma, {
    taskId: task.id,
    userId,
    type: "snoozed",
    payload: { via: "assistant", until: until.toISOString() },
  });
  return {
    ok: true,
    summary: `Snoozed "${updated.title}"`,
    taskId: updated.id,
    taskTitle: updated.title,
    httpBody: updated,
    undo: { kind: "snooze", taskId: updated.id },
    changed: true,
  };
}

export async function updateTaskFields(
  userId: string,
  taskId: string,
  fields: {
    title?: string;
    notes?: string | null;
    bucketName?: string | null;
    estimateMinutes?: number | null;
    importance?: "low" | "medium" | "high";
    waitingOn?: string | null;
  }
): Promise<TaskOp> {
  const task = await ownedTask(userId, taskId);
  if (!task) return { ok: false, status: 404, error: "Task not found" };
  const data: Record<string, unknown> = {};
  if (fields.title) data.title = fields.title.trim();
  if (fields.notes !== undefined) data.notes = fields.notes;
  if (fields.estimateMinutes !== undefined) data.estimateMinutes = fields.estimateMinutes;
  if (fields.importance) data.importance = fields.importance;
  if (fields.waitingOn !== undefined) data.waitingOn = fields.waitingOn;
  if (fields.bucketName) {
    const bucket = await prisma.bucket.findFirst({
      where: { userId, archivedAt: null, name: { equals: fields.bucketName, mode: "insensitive" } },
    });
    if (!bucket) return { ok: false, status: 400, error: `No bucket named "${fields.bucketName}"` };
    data.bucketId = bucket.id;
  }
  const updated = await prisma.task.update({ where: { id: task.id }, data });
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "updated", payload: { via: "assistant", fields } });
  let learnedNote = "";
  if (typeof fields.estimateMinutes === "number" && fields.estimateMinutes > 0 && fields.estimateMinutes !== task.estimateMinutes) {
    await rememberEstimate(userId, updated.title, fields.estimateMinutes, task.estimateMinutes);
    learnedNote = ` Similar tasks will start at ${fields.estimateMinutes} minutes.`;
  }
  if (typeof data.bucketId === "string" && data.bucketId !== task.bucketId) {
    await rememberBucketChoice(userId, updated.title, data.bucketId);
  }
  return {
    ok: true,
    summary: `Updated "${updated.title}".${learnedNote}`,
    taskId: updated.id,
    taskTitle: updated.title,
    httpBody: updated,
    changed: true,
  };
}

export async function createAssistantTask(
  userId: string,
  input: {
    title: string;
    horizon?: Exclude<HorizonName, "past" | "waiting"> | null;
    bucketName?: string | null;
    estimateMinutes?: number | null;
    importance?: "low" | "medium" | "high" | null;
    notes?: string | null;
    repeat?: "none" | "daily" | "weekly" | "monthly" | null;
    repeatWeekday?: number | null;
    repeatWeekOfMonth?: number | null;
    repeatMonthday?: number | null;
    timeMinutes?: number | null;
  }
): Promise<TaskOp> {
  const title = input.title.trim();
  if (!title) return { ok: false, status: 400, error: "A task needs a title" };
  const { todayISO, tz, windows } = await clock(userId);
  const home = await ensureDefaultBucket(userId);
  const buckets = await prisma.bucket.findMany({ where: { userId, archivedAt: null } });
  const lessons = await listBucketLessons(userId);
  let bucketId = home.id;
  if (input.bucketName) {
    const match = buckets.find((b) => b.name.toLowerCase() === input.bucketName!.toLowerCase());
    if (match) bucketId = match.id;
  }
  // A bucket they named wins over one learned from past moves.
  const learned = input.bucketName && bucketId !== home.id ? null : matchLesson(title, lessons);
  if (learned) {
    const match = buckets.find((b) => b.name.toLowerCase() === learned.toLowerCase());
    if (match) bucketId = match.id;
  }
  // No estimate given: start from what they told us last time for the same kind of task.
  const guessed = input.estimateMinutes == null ? await learnedEstimate(userId, title) : null;
  const horizon = input.horizon ?? "today";
  const dated = horizon !== "later";
  const task = await prisma.task.create({
    data: {
      userId,
      title,
      notes: input.notes ?? undefined,
      origin: "assistant",
      status: dated ? "active" : "captured",
      bucketId,
      importance: input.importance ?? undefined,
      estimateMinutes: input.estimateMinutes ?? guessed ?? undefined,
      estimateConfidence: input.estimateMinutes == null && guessed != null ? "low" : undefined,
      attentionDate: horizon === "later" ? undefined : attentionOn(horizon, windows, tz, input.timeMinutes),
    },
  });
  const repeat = specFromFields(input);
  if (repeat) await attachRepeatRule(prisma, task.id, repeat, todayISO);
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "created", payload: { via: "live", horizon } });
  const place = horizon === "later" ? "Later" : horizon;
  return {
    ok: true,
    summary:
      (repeat ? `Added "${title}" ${describeRepeat(repeat)}.` : `Added "${title}". It's in ${place}.`) +
      (guessed != null ? ` Estimated ${guessed} minutes, from last time.` : ""),
    taskId: task.id,
    taskTitle: title,
    httpBody: task,
    changed: true,
  };
}

export async function listTasksForAssistant(
  userId: string,
  filter: { horizon?: HorizonName | "all"; bucketName?: string; status?: string; limit?: number }
) {
  const { windows } = await clock(userId);
  const limit = Math.max(1, Math.min(20, filter.limit ?? 12));
  let bucketId: string | undefined;
  if (filter.bucketName) {
    const bucket = await prisma.bucket.findFirst({
      where: { userId, archivedAt: null, name: { equals: filter.bucketName, mode: "insensitive" } },
    });
    if (!bucket) return { ok: true as const, summary: `No bucket named "${filter.bucketName}".`, tasks: [] };
    bucketId = bucket.id;
  }
  const tasks = await prisma.task.findMany({
    where: {
      userId,
      ...(bucketId ? { bucketId } : {}),
      status: filter.status ? (filter.status as Task["status"]) : { in: ["captured", "active"] },
    },
    orderBy: { updatedAt: "desc" },
    take: 80,
    include: { bucket: true },
  });
  const horizon = filter.horizon && filter.horizon !== "all" ? filter.horizon : null;
  const placed = tasks
    .filter((task) => (horizon ? classifyTask(task, windows) === horizon : true))
    .slice(0, limit)
    .map((task) => ({
      id: task.id,
      title: task.title,
      status: task.status,
      horizon: classifyTask(task, windows),
      bucket: task.bucket?.name ?? null,
      estimateMinutes: task.estimateMinutes,
    }));
  const summary =
    placed.length === 0
      ? "No matching tasks."
      : placed.map((task) => `${task.title} (${task.horizon})`).join("; ");
  return { ok: true as const, summary, tasks: placed };
}

export async function searchTasksForAssistant(userId: string, query: string) {
  const tasks = await prisma.task.findMany({
    where: { userId, status: { in: ["captured", "active", "completed"] }, droppedAt: null, archivedAt: null },
    orderBy: { updatedAt: "desc" },
    take: 80,
  });
  const match = resolveTaskQuery(query, tasks);
  if (!match) {
    return { ok: true as const, ambiguous: true, summary: `Couldn't tell which task you meant by "${query}".`, tasks: [] };
  }
  return {
    ok: true as const,
    ambiguous: false,
    summary: match.title,
    tasks: [{ id: match.id, title: match.title, status: match.status }],
  };
}

export async function easyWinsForAssistant(userId: string, minutes: number, bucketName?: string): Promise<{
  ok: true;
  summary: string;
  tasks: EasyWin[];
}> {
  const { tz } = await clock(userId);
  const done = await taskIdsDoneToday(userId, tz);
  let bucketId: string | undefined;
  if (bucketName) {
    const bucket = await prisma.bucket.findFirst({
      where: { userId, archivedAt: null, name: { equals: bucketName, mode: "insensitive" } },
    });
    if (!bucket) return { ok: true, summary: `No bucket named "${bucketName}".`, tasks: [] };
    bucketId = bucket.id;
  }
  const open = await prisma.task.findMany({
    where: { userId, status: { in: ["captured", "active"] }, archivedAt: null, ...(bucketId ? { bucketId } : {}) },
    orderBy: { updatedAt: "desc" },
    take: 80,
  });
  const wins = rankEasyWins(
    open.filter((task) => !done.has(task.id)),
    minutes
  );
  const summary =
    wins.length === 0
      ? `No easy wins that fit in ${minutes} minutes.`
      : wins.map((win) => `${win.title} (~${win.estimateMinutes ?? win.assumedMinutes}m)`).join("; ");
  return { ok: true, summary, tasks: wins };
}

/** "open" for edits and Done, "closed" for reopen: an old finished "Buy milk" must not block the new one. */
export async function resolveOwnedTask(
  userId: string,
  taskId: string | undefined,
  query: string | undefined,
  scope: "open" | "closed" | "any" = "any",
) {
  if (taskId) {
    const task = await ownedTask(userId, taskId);
    return task;
  }
  if (!query) return null;
  const statuses: Task["status"][] =
    scope === "open" ? ["captured", "active"] : scope === "closed" ? ["completed", "dropped"] : ["captured", "active", "completed", "dropped"];
  const tasks = await prisma.task.findMany({
    where: { userId, status: { in: statuses } },
    orderBy: { updatedAt: "desc" },
    take: 80,
  });
  return resolveTaskQuery(query, tasks);
}
