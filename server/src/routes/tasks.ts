import { Router } from "express";
import { z } from "zod";
import { prisma } from "../db/client.js";
import { requireAuth } from "../middleware/requireAuth.js";
import { logTaskEvent } from "../lib/taskEvents.js";
import { ensureDefaultBucket } from "../lib/defaultBucket.js";
import { listBucketLessons, matchLesson, rememberBucketChoice } from "../lib/assistant/bucketLessons.js";
import { attachRepeatRule, materializeRange, OCCURRENCE_HORIZON_DAYS, ruleInput, topUpOccurrences } from "../lib/tasks/repeat.js";
import { captureRepeat, describeRepeat, stripRepeatPhrase } from "../lib/repeatPhrase.js";
import {
  addDaysToDateString,
  getCurrentDateInTimeZone,
  validTimeZone,
  getUpcomingWeekdayOffsets,
  getWeekdayName,
  dateAtMinutes,
  startOfDayInTimeZone,
} from "../lib/timezone.js";
import { parseMultiCaptureText, type CaptureIntent } from "../lib/assistant/intentParser.js";
import { bucketIdsByName } from "../lib/bucketFilter.js";
import {
  classifyDateString,
  classifyTask,
  horizonWindows,
  type HorizonName,
} from "../lib/horizons.js";
import { archiveTask, completeTask, dropTask, reopenTask, setHorizon, snoozeTask } from "../lib/tasks/service.js";
const taskListInclude = {
  bucket: true,
  featureRequest: { select: { status: true, prUrl: true } },
  preps: { select: { mode: true, status: true, updatedAt: true } },
} as const;

export const tasksRouter = Router();
tasksRouter.use(requireAuth);

async function getUserClock(userId: string): Promise<{ tz: string; weekStartsOn: number }> {
  const prefs = await prisma.userPreferences.findUnique({ where: { userId } });
  return {
    tz: prefs?.timezone ?? "UTC",
    weekStartsOn: prefs?.weekStartsOn ?? 0,
  };
}

async function materializeOccurrences(taskId: string, recurrenceRuleId: string) {
  const rule = await prisma.recurrenceRule.findUnique({ where: { id: recurrenceRuleId } });
  if (!rule) return;
  const today = new Date().toISOString().slice(0, 10);
  const input = ruleInput(rule);
  await materializeRange(prisma, taskId, input, input.startDate, addDaysToDateString(today, OCCURRENCE_HORIZON_DAYS));
}

// ---------- Create ----------

const recurrenceSchema = z.object({
  frequency: z.enum(["daily", "weekly", "monthly"]),
  interval: z.number().int().min(1).default(1),
  byWeekday: z.array(z.number().int().min(0).max(6)).optional(),
  byMonthday: z.number().int().min(1).max(31).optional(),
  // Monthly on the Nth weekday: 1..5, or -1 for the last. Needs one byWeekday.
  bySetPos: z.number().int().min(-1).max(5).refine((n) => n !== 0).nullable().optional(),
  startDate: z.string(), // YYYY-MM-DD
  endDate: z.string().optional(),
});

const createTaskSchema = z.object({
  title: z.string().min(1).max(500),
  notes: z.string().max(5000).optional(),
  bucketId: z.string().uuid().optional(),
  goalId: z.string().uuid().optional(),
  attentionDate: z.string().datetime().optional(),
  hardDeadline: z.string().datetime().optional(),
  deadlineSource: z.enum(["explicit", "inferred"]).optional(),
  estimateMinutes: z.number().int().min(0).optional(),
  importance: z.enum(["low", "medium", "high"]).optional(),
  effort: z.enum(["low", "medium", "high"]).nullable().optional(),
  waitingOn: z.string().max(500).optional(),
  status: z.enum(["captured", "active"]).default("active"),
  recurrence: recurrenceSchema.optional(),
});

tasksRouter.post("/", async (req, res) => {
  const parsed = createTaskSchema.safeParse(req.body);
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }
  const userId = req.session.userId!;
  const data = parsed.data;

  // Never invent a hard deadline: only accept one if explicitly provided by caller.
  if (data.hardDeadline && !data.deadlineSource) {
    data.deadlineSource = "explicit";
  }

  let recurrenceRuleId: string | undefined;
  if (data.recurrence) {
    const rule = await prisma.recurrenceRule.create({
      data: {
        frequency: data.recurrence.frequency,
        interval: data.recurrence.interval,
        byWeekday: data.recurrence.byWeekday ?? [],
        byMonthday: data.recurrence.byMonthday,
        bySetPos: data.recurrence.frequency === "monthly" ? data.recurrence.bySetPos ?? null : null,
        startDate: new Date(`${data.recurrence.startDate}T00:00:00Z`),
        endDate: data.recurrence.endDate ? new Date(`${data.recurrence.endDate}T00:00:00Z`) : undefined,
      },
    });
    recurrenceRuleId = rule.id;
  }

  if (data.bucketId) {
    const bucket = await prisma.bucket.findFirst({ where: { id: data.bucketId, userId } });
    if (!bucket) return res.status(400).json({ error: "bucketId does not belong to this user" });
  } else {
    data.bucketId = (await ensureDefaultBucket(userId)).id;
  }
  if (data.goalId) {
    const goal = await prisma.goal.findFirst({ where: { id: data.goalId, userId } });
    if (!goal) return res.status(400).json({ error: "goalId does not belong to this user" });
  }

  const task = await prisma.task.create({
    data: {
      userId,
      bucketId: data.bucketId,
      goalId: data.goalId,
      title: data.title,
      notes: data.notes,
      status: data.status,
      attentionDate: data.attentionDate ? new Date(data.attentionDate) : undefined,
      hardDeadline: data.hardDeadline ? new Date(data.hardDeadline) : undefined,
      deadlineSource: data.deadlineSource,
      estimateMinutes: data.estimateMinutes,
      importance: data.importance,
      waitingOn: data.waitingOn,
      recurrenceRuleId,
    },
  });

  await logTaskEvent(prisma, { taskId: task.id, userId, type: "created", payload: { title: task.title } });

  if (recurrenceRuleId) {
    await materializeOccurrences(task.id, recurrenceRuleId);
  }

  const full = await prisma.task.findUnique({
    where: { id: task.id },
    include: { occurrences: true, recurrenceRule: true },
  });
  res.status(201).json(full);
});

// ---------- Quick text capture ----------
// Phase 2, core slice: if OPENAI_API_KEY is configured, the input text is
// run through a structured intent parser (see lib/assistant/intentParser.ts)
// to *suggest* a bucket/importance/estimate/rough date. The parser can only
// choose from this user's own existing buckets (never invents one), never
// resolves absolute dates itself (the server does that date math, not the
// model), and any failure/timeout/invalid response degrades to exactly the
// old deterministic behavior below. "addToToday" from the caller (an
// explicit user action, e.g. tapping it on the Today page) always wins over
// any AI-inferred date, since it's a direct instruction.
//
// Why no hard deadline from AI: per the master prompt, hard deadlines must
// never be invented. Even when the text clearly says "due Friday", the
// resulting hardDeadline is tagged deadlineSource="inferred" (never
// "explicit") -- "explicit" is reserved for dates a user set directly via
// the Details panel, not text the assistant interpreted.
// Raised from the original 500 (single task) to comfortably fit a
// multi-task dump (~20 short lines) without inviting someone to paste a
// whole document in.
const quickCaptureSchema = z.object({
  text: z.string().min(1).max(4000),
  addToToday: z.boolean().optional(),
  bucketId: z.string().min(1).max(80).nullish(),
});

// Safety cap on the deterministic (no-AI) newline-split fallback. The AI
// path is already capped at 20 by MultiCaptureSchema; this keeps the
// no-API-key path from turning one giant paste into hundreds of tasks.
const MAX_FALLBACK_LINES = 20;

interface QuickCaptureTaskData {
  userId: string;
  title: string;
  status: "captured" | "active";
  origin: "manual" | "assistant";
  attentionDate?: Date;
  hardDeadline?: Date;
  deadlineSource?: "inferred";
  bucketId?: string;
  importance?: "low" | "medium" | "high";
  estimateMinutes?: number;
  estimateConfidence?: "low" | "medium" | "high";
  waitingOn?: string;
}

// Builds the create() payload for a single captured item. AI dates are
// always "inferred". No date clue → Today. A named day or "later" wins.
function buildQuickCaptureData(
  userId: string,
  rawText: string,
  intent: CaptureIntent | null,
  addToToday: boolean,
  todayISO: string,
  tz: string,
  buckets: { id: string; name: string }[],
  lessons: { phrase: string; bucketName: string }[] = [],
  defaultBucketId?: string,
  preferredBucketId?: string
): QuickCaptureTaskData {
  const data: QuickCaptureTaskData = {
    userId,
    title: rawText,
    status: "captured",
    origin: "manual",
  };

  if (intent) {
    data.origin = "assistant";
    if (intent.cleanTitle.trim()) data.title = intent.cleanTitle.trim();
    if (intent.importance) data.importance = intent.importance;
    if (intent.waitingOn) data.waitingOn = intent.waitingOn;
    if (intent.estimateMinutes != null && intent.estimateMinutes > 0) {
      data.estimateMinutes = intent.estimateMinutes;
      data.estimateConfidence = "medium";
    }
    if (intent.bucketName) {
      const match = buckets.find((b) => b.name.toLowerCase() === intent.bucketName!.toLowerCase());
      if (match) data.bucketId = match.id;
    }
  }

  const learned = matchLesson(data.title, lessons);
  if (learned) {
    const match = buckets.find((b) => b.name.toLowerCase() === learned.toLowerCase());
    if (match) data.bucketId = match.id;
  }
  if (!data.bucketId && defaultBucketId) data.bucketId = defaultBucketId;
  if (preferredBucketId && buckets.some((bucket) => bucket.id === preferredBucketId)) {
    data.bucketId = preferredBucketId;
  }

  const hasDate = intent != null && intent.dateKind !== "none" && intent.dateDaysFromNow != null;
  if (hasDate && intent) {
    const resolvedDateStr = addDaysToDateString(todayISO, intent.dateDaysFromNow!);
    const resolvedDate =
      intent.timeMinutes == null
        ? startOfDayInTimeZone(resolvedDateStr, tz)
        : dateAtMinutes(resolvedDateStr, tz, intent.timeMinutes);
    data.status = "active";
    if (intent.dateKind === "hard") {
      data.hardDeadline = resolvedDate;
      data.deadlineSource = "inferred";
    } else {
      data.attentionDate = resolvedDate;
    }
  } else if (addToToday && intent?.dateKind !== "soft") {
    data.status = "active";
    data.attentionDate = new Date();
  }

  return data;
}

tasksRouter.post("/quick-capture", async (req, res) => {
  const parsed = quickCaptureSchema.safeParse(req.body);
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }
  const userId = req.session.userId!;
  const text = parsed.data.text.trim();
  const clock = await getUserClock(userId);
  const tz = clock.tz;
  const todayISO = getCurrentDateInTimeZone(tz);
  const todayWeekday = getWeekdayName(todayISO);

  const home = await ensureDefaultBucket(userId);
  const buckets = await prisma.bucket.findMany({ where: { userId, archivedAt: null } });
  const bucketNames = buckets.map((b) => b.name);
  const lessons = await listBucketLessons(userId);

  // The model decides whether this is one task or several (and extracts
  // structured fields for each). If AI assistance is unavailable, fall
  // back to a purely deterministic split: one task per non-empty line.
  // A single line with no newlines just becomes one task, identical to
  // the original Phase 1 behavior -- zero regression for that case.
  const multiIntent = await parseMultiCaptureText(text, {
    todayISO,
    todayWeekday,
    upcomingWeekdayOffsets: getUpcomingWeekdayOffsets(todayISO),
    bucketNames,
    lessons,
  });

  let rawItems: string[];
  let intents: (CaptureIntent | null)[];
  if (multiIntent) {
    rawItems = multiIntent.map((intent) => intent.cleanTitle.trim() || text);
    intents = multiIntent;
  } else {
    rawItems = text
      .split("\n")
      .map((line) => line.trim())
      .filter(Boolean)
      .slice(0, MAX_FALLBACK_LINES);
    if (rawItems.length === 0) rawItems = [text];
    intents = rawItems.map(() => null);
  }

  const windows = horizonWindows(todayISO, tz, clock.weekStartsOn);
  const createdTasks = [];
  for (let i = 0; i < rawItems.length; i++) {
    // A capture lands on Today unless the caller sends addToToday: false, which keeps it in Later.
    const addToToday = parsed.data.addToToday !== false;
    const requested = parsed.data.bucketId ?? undefined;
    const openBucket = requested && buckets.some((bucket) => bucket.id === requested) ? requested : undefined;
    // The words the person typed for this item. With several AI-split items
    // the per-item words are gone, so only the AI's repeat fields count there.
    const typed = intents[i] ? (rawItems.length === 1 ? text : null) : rawItems[i];
    const repeat = captureRepeat(typed, intents[i]);
    const data = buildQuickCaptureData(userId, rawItems[i], intents[i], addToToday, todayISO, tz, buckets, lessons, home.id, openBucket);
    if (repeat) {
      // A repeating task shows up on its days, not as a dated one-off.
      data.title = stripRepeatPhrase(data.title);
      delete data.attentionDate;
      delete data.hardDeadline;
      delete data.deadlineSource;
      data.status = "active";
    }
    const created = await prisma.task.create({ data });
    if (repeat) await attachRepeatRule(prisma, created.id, repeat, todayISO);
    await logTaskEvent(prisma, {
      taskId: created.id,
      userId,
      type: "created",
      payload: {
        via: "quick-capture",
        assisted: Boolean(intents[i]),
        batchSize: rawItems.length,
        ...(repeat ? { repeat: describeRepeat(repeat) } : {}),
      },
    });
    if (!repeat) {
      createdTasks.push({ ...created, horizon: classifyTask(created, windows) });
      continue;
    }
    const full = await prisma.task.findUniqueOrThrow({
      where: { id: created.id },
      include: {
        recurrenceRule: true,
        occurrences: { orderBy: { occurrenceDate: "asc" }, take: 1 },
      },
    });
    const first = full.occurrences[0]?.occurrenceDate.toISOString().slice(0, 10);
    const { occurrences: _occurrences, ...task } = full;
    createdTasks.push({
      ...task,
      horizon: first ? classifyDateString(first, windows) : "later",
      repeatLine: describeRepeat(repeat),
    });
  }

  res.status(201).json(createdTasks);
});

// ---------- List / views ----------

tasksRouter.get("/", async (req, res) => {
  const userId = req.session.userId!;
  const requested = (req.query.view as string) ?? "all";
  const view = requested === "upcoming" ? "nextWeek" : requested;
  const bucketId = req.query.bucketId as string | undefined;
  const search = req.query.search as string | undefined;
  const statusFilter = req.query.status as string | undefined;
  const excludeName = typeof req.query.excludeBucketName === "string" ? req.query.excludeBucketName : "";

  const clock = await getUserClock(userId);
  const asked = typeof req.query.tz === "string" ? req.query.tz : "";
  const tz = validTimeZone(asked) ? asked : clock.tz;
  const today = getCurrentDateInTimeZone(tz);
  const windows = horizonWindows(today, tz, clock.weekStartsOn);

  const archivedView = view === "archived";
  const baseWhere: Record<string, unknown> = { userId, archivedAt: archivedView ? { not: null } : null };
  if (bucketId) baseWhere.bucketId = bucketId;
  else if (excludeName) {
    const hidden = await bucketIdsByName(prisma, userId, excludeName);
    if (hidden.length > 0) {
      baseWhere.AND = [{ OR: [{ bucketId: null }, { bucketId: { notIn: hidden } }] }];
    }
  }
  if (search) baseWhere.title = { contains: search, mode: "insensitive" };

  if (archivedView) {
    const tasks = await prisma.task.findMany({
      where: baseWhere,
      orderBy: { archivedAt: "desc" },
      include: taskListInclude,
    });
    return res.json(tasks);
  }

  if (view === "captured") {
    const tasks = await prisma.task.findMany({
      where: { ...baseWhere, status: "captured" },
      orderBy: { createdAt: "desc" },
      include: taskListInclude,
    });
    return res.json(tasks);
  }

  if (view === "past" || view === "today" || view === "tomorrow" || view === "nextWeek" || view === "later" || view === "waiting") {
    const horizon = view as HorizonName;
    const now = new Date();
    if (horizon === "today" || horizon === "tomorrow" || horizon === "nextWeek") {
      await topUpOccurrences(prisma, userId, today);
    }
    const bucketAnd = Array.isArray(baseWhere.AND) ? (baseWhere.AND as object[]) : [];
    const openTasks = await prisma.task.findMany({
      where: {
        ...baseWhere,
        status: { in: ["captured", "active"] },
        recurrenceRuleId: null,
        AND: [...bucketAnd, { OR: [{ snoozedUntil: null }, { snoozedUntil: { lte: now } }] }],
      },
      include: taskListInclude,
    });
    const placed = openTasks
      .filter((task) => classifyTask(task, windows) === horizon)
      .sort((a, b) => {
        if (horizon === "later" || horizon === "waiting") return b.createdAt.getTime() - a.createdAt.getTime();
        if (horizon === "past") {
          const aTime = (a.attentionDate ?? a.hardDeadline)?.getTime() ?? 0;
          const bTime = (b.attentionDate ?? b.hardDeadline)?.getTime() ?? 0;
          return bTime - aTime;
        }
        const aTime = (a.attentionDate ?? a.hardDeadline)?.getTime() ?? 0;
        const bTime = (b.attentionDate ?? b.hardDeadline)?.getTime() ?? 0;
        return aTime - bTime;
      });

    const completedToday =
      horizon === "today"
        ? await prisma.task.findMany({
            where: {
              ...baseWhere,
              status: "completed",
              recurrenceRuleId: null,
              completedAt: { gte: windows.todayStart, lte: windows.todayEnd },
            },
            include: taskListInclude,
            orderBy: { completedAt: "desc" },
          })
        : [];

    const pendingOccurrences = await prisma.taskOccurrence.findMany({
      where: {
        status: "pending",
        task: { ...baseWhere, status: "active", recurrenceRuleId: { not: null } },
      },
      include: { task: { include: { bucket: true, recurrenceRule: true } } },
      orderBy: { occurrenceDate: "asc" },
    });
    const completedOccurrences =
      horizon === "today"
        ? await prisma.taskOccurrence.findMany({
            where: {
              status: "completed",
              occurrenceDate: { gte: windows.todayStart, lte: windows.todayEnd },
              task: { ...baseWhere, status: "active", recurrenceRuleId: { not: null } },
            },
            include: { task: { include: { bucket: true, recurrenceRule: true } } },
            orderBy: { occurrenceDate: "asc" },
          })
        : [];
    const occurrences = [...pendingOccurrences, ...completedOccurrences].filter((occurrence) => {
      const day = occurrence.occurrenceDate.toISOString().slice(0, 10);
      return horizon !== "waiting" && classifyDateString(day, windows) === horizon;
    });

    return res.json({ tasks: [...placed, ...completedToday], occurrences });
  }

  // "all"
  const where: Record<string, unknown> = { ...baseWhere };
  if (statusFilter) {
    where.status = statusFilter;
  } else {
    where.status = { in: ["captured", "active"] };
  }
  const tasks = await prisma.task.findMany({
    where,
    orderBy: { createdAt: "desc" },
    include: { ...taskListInclude, recurrenceRule: true, occurrences: { orderBy: { occurrenceDate: "desc" }, take: 10 } },
  });
  res.json(tasks);
});

tasksRouter.get("/:id", async (req, res) => {
  const userId = req.session.userId!;
  const task = await prisma.task.findFirst({
    where: { id: req.params.id, userId },
    include: { bucket: true, goal: true, occurrences: true, recurrenceRule: true, events: { orderBy: { createdAt: "desc" } } },
  });
  if (!task) return res.status(404).json({ error: "Task not found" });
  res.json(task);
});

// ---------- Edit ----------

const updateTaskSchema = z.object({
  title: z.string().min(1).max(500).optional(),
  notes: z.string().max(5000).nullable().optional(),
  bucketId: z.string().uuid().nullable().optional(),
  goalId: z.string().uuid().nullable().optional(),
  attentionDate: z.string().datetime().nullable().optional(),
  status: z.enum(["captured", "active", "completed", "dropped"]).optional(),
  hardDeadline: z.string().datetime().nullable().optional(),
  deadlineSource: z.enum(["explicit", "inferred"]).nullable().optional(),
  estimateMinutes: z.number().int().min(0).nullable().optional(),
  actualMinutes: z.number().int().min(0).nullable().optional(),
  importance: z.enum(["low", "medium", "high"]).optional(),
  effort: z.enum(["low", "medium", "high"]).nullable().optional(),
  waitingOn: z.string().max(500).nullable().optional(),
  recurrence: recurrenceSchema.nullable().optional(),
});

async function applyRecurrence(taskId: string, recurrence: z.infer<typeof recurrenceSchema> | null, previousRuleId: string | null) {
  await prisma.taskOccurrence.deleteMany({ where: { taskId, status: "pending" } });
  if (!recurrence) {
    await prisma.task.update({ where: { id: taskId }, data: { recurrenceRuleId: null } });
    if (previousRuleId) {
      const stillUsed = await prisma.task.count({ where: { recurrenceRuleId: previousRuleId } });
      if (stillUsed === 0) await prisma.recurrenceRule.delete({ where: { id: previousRuleId } }).catch(() => undefined);
    }
    return;
  }
  const rule = await prisma.recurrenceRule.create({
    data: {
      frequency: recurrence.frequency,
      interval: recurrence.interval,
      byWeekday: recurrence.byWeekday ?? [],
      byMonthday: recurrence.byMonthday,
      bySetPos: recurrence.frequency === "monthly" ? recurrence.bySetPos ?? null : null,
      startDate: new Date(`${recurrence.startDate.slice(0, 10)}T00:00:00Z`),
      endDate: recurrence.endDate ? new Date(`${recurrence.endDate.slice(0, 10)}T00:00:00Z`) : null,
    },
  });
  await prisma.task.update({
    where: { id: taskId },
    data: { recurrenceRuleId: rule.id, status: "active" },
  });
  await materializeOccurrences(taskId, rule.id);
  if (previousRuleId && previousRuleId !== rule.id) {
    const stillUsed = await prisma.task.count({ where: { recurrenceRuleId: previousRuleId } });
    if (stillUsed === 0) await prisma.recurrenceRule.delete({ where: { id: previousRuleId } }).catch(() => undefined);
  }
}

tasksRouter.patch("/:id", async (req, res) => {
  const parsed = updateTaskSchema.safeParse(req.body);
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }
  const userId = req.session.userId!;
  const task = await prisma.task.findFirst({ where: { id: req.params.id, userId } });
  if (!task) return res.status(404).json({ error: "Task not found" });

  const data: Record<string, unknown> = { ...parsed.data };
  delete data.recurrence;
  if ("attentionDate" in data) data.attentionDate = data.attentionDate ? new Date(data.attentionDate as string) : null;
  if ("hardDeadline" in data) data.hardDeadline = data.hardDeadline ? new Date(data.hardDeadline as string) : null;
  if ("bucketId" in parsed.data) {
    const next = parsed.data.bucketId || (await ensureDefaultBucket(userId)).id;
    const bucket = await prisma.bucket.findFirst({ where: { id: next, userId, archivedAt: null } });
    if (!bucket) return res.status(400).json({ error: "bucketId does not belong to this user" });
    data.bucketId = next;
    if (next !== task.bucketId) {
      await rememberBucketChoice(userId, parsed.data.title ?? task.title, next);
    }
  }

  const updated = await prisma.task.update({ where: { id: task.id }, data });
  if ("recurrence" in parsed.data) {
    await applyRecurrence(task.id, parsed.data.recurrence ?? null, task.recurrenceRuleId);
  }
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "updated", payload: parsed.data as Record<string, unknown> });
  const full = await prisma.task.findUnique({
    where: { id: task.id },
    include: { ...taskListInclude, recurrenceRule: true },
  });
  res.json(full ?? updated);
});

// ---------- Lifecycle actions ----------

tasksRouter.post("/:id/complete", async (req, res) => {
  const result = await completeTask(req.session.userId!, req.params.id, "refuse-recurring");
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json(result.httpBody);
});

tasksRouter.post("/:id/undo", async (req, res) => {
  const userId = req.session.userId!;
  const task = await prisma.task.findFirst({ where: { id: req.params.id, userId } });
  if (!task) return res.status(404).json({ error: "Task not found" });
  const updated = await prisma.task.update({
    where: { id: task.id },
    data: { status: "active", completedAt: null },
  });
  await logTaskEvent(prisma, { taskId: task.id, userId, type: "uncompleted" });
  res.json(updated);
});

const horizonSchema = z.object({
  horizon: z.enum(["today", "tomorrow", "nextWeek", "later", "waiting"]),
  tz: z.string().min(1).max(100).optional(),
});
tasksRouter.post("/:id/horizon", async (req, res) => {
  const parsed = horizonSchema.safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: parsed.error.flatten() });
  const result = await setHorizon(req.session.userId!, req.params.id, parsed.data.horizon, parsed.data.tz);
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json(result.httpBody);
});

const snoozeSchema = z.object({ until: z.string().datetime() });
tasksRouter.post("/:id/snooze", async (req, res) => {
  const parsed = snoozeSchema.safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: parsed.error.flatten() });
  const result = await snoozeTask(req.session.userId!, req.params.id, new Date(parsed.data.until));
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json(result.httpBody);
});

tasksRouter.post("/:id/drop", async (req, res) => {
  const result = await dropTask(req.session.userId!, req.params.id);
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json(result.httpBody);
});

tasksRouter.post("/:id/archive", async (req, res) => {
  const result = await archiveTask(req.session.userId!, req.params.id);
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json(result.httpBody);
});

tasksRouter.post("/:id/reopen", async (req, res) => {
  const result = await reopenTask(req.session.userId!, req.params.id);
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json(result.httpBody);
});

// ---------- Occurrence completion (recurring tasks) ----------

tasksRouter.post("/:id/occurrences/:occurrenceId/complete", async (req, res) => {
  const userId = req.session.userId!;
  const task = await prisma.task.findFirst({ where: { id: req.params.id, userId } });
  if (!task) return res.status(404).json({ error: "Task not found" });
  const occurrence = await prisma.taskOccurrence.findFirst({
    where: { id: req.params.occurrenceId, taskId: task.id },
  });
  if (!occurrence) return res.status(404).json({ error: "Occurrence not found" });

  const updated = await prisma.taskOccurrence.update({
    where: { id: occurrence.id },
    data: { status: "completed", completedAt: new Date() },
  });
  // Completing one occurrence never affects any other occurrence row.
  await logTaskEvent(prisma, {
    taskId: task.id,
    userId,
    type: "completed",
    payload: { occurrenceId: occurrence.id, occurrenceDate: occurrence.occurrenceDate },
  });
  res.json(updated);
});

tasksRouter.post("/:id/occurrences/:occurrenceId/undo", async (req, res) => {
  const userId = req.session.userId!;
  const task = await prisma.task.findFirst({ where: { id: req.params.id, userId } });
  if (!task) return res.status(404).json({ error: "Task not found" });
  const occurrence = await prisma.taskOccurrence.findFirst({
    where: { id: req.params.occurrenceId, taskId: task.id },
  });
  if (!occurrence) return res.status(404).json({ error: "Occurrence not found" });

  const updated = await prisma.taskOccurrence.update({
    where: { id: occurrence.id },
    data: { status: "pending", completedAt: null },
  });
  await logTaskEvent(prisma, {
    taskId: task.id,
    userId,
    type: "uncompleted",
    payload: { occurrenceId: occurrence.id, occurrenceDate: occurrence.occurrenceDate },
  });
  res.json(updated);
});
