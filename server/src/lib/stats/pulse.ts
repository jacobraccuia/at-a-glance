import { getCurrentDateInTimeZone } from "../timezone.js";

export interface PulseInputTask {
  status: string;
  createdAt: Date;
  completedAt: Date | null;
  attentionDate: Date | null;
  hardDeadline: Date | null;
}

export interface PulseInputOccurrence {
  status: string;
  createdAt: Date;
  completedAt: Date | null;
  occurrenceDate: Date;
}

export interface TaskPulse {
  completedThisWeek: number;
  activeBacklog: number;
  byBucket: { bucketId: string | null; count: number }[];
  made: number;
  madeThisWeek: number;
  solved: number;
  solvedThisWeek: number;
  typicalSolveMinutes: number | null;
  dueCompared: number;
  dueEarly: number;
  dueOnTime: number;
  dueLate: number;
  dueMedianMinutes: number | null;
}

function median(values: number[]): number | null {
  if (values.length === 0) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  if (sorted.length % 2 === 1) return sorted[mid];
  return Math.round((sorted[mid - 1] + sorted[mid]) / 2);
}

function minutesBetween(start: Date, end: Date): number | null {
  const minutes = Math.round((end.getTime() - start.getTime()) / 60000);
  return minutes >= 0 ? minutes : null;
}

/** Midnight in the account zone or in UTC means the person picked a day and no clock. */
export function isDateOnly(date: Date, tz: string): boolean {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: tz,
    hour: "numeric",
    minute: "numeric",
    hourCycle: "h23",
  }).formatToParts(date);
  const num = (type: Intl.DateTimeFormatPartTypes) => Number(parts.find((p) => p.type === type)?.value ?? NaN);
  const hour = num("hour") === 24 ? 0 : num("hour");
  if (hour === 0 && num("minute") === 0) return true;
  return date.getUTCHours() === 0 && date.getUTCMinutes() === 0;
}

/** Calendar day the due stamp stands for. UTC midnight keeps its UTC date. */
function dueDay(due: Date, tz: string): string {
  if (due.getUTCHours() === 0 && due.getUTCMinutes() === 0) return due.toISOString().slice(0, 10);
  return getCurrentDateInTimeZone(tz, due);
}

/** Signed minutes against the due stamp. Negative means finished early. */
export function dueDeltaMinutes(completed: Date, due: Date, tz: string): number {
  if (!isDateOnly(due, tz)) return Math.round((completed.getTime() - due.getTime()) / 60000);
  const done = Date.parse(getCurrentDateInTimeZone(tz, completed));
  const target = Date.parse(dueDay(due, tz));
  return Math.round((done - target) / 86400000) * 1440;
}

export function buildPulse(args: {
  tasks: PulseInputTask[];
  occurrences: PulseInputOccurrence[];
  weekStart: Date;
  tz: string;
  activeBacklog: number;
  byBucket: { bucketId: string | null; count: number }[];
}): TaskPulse {
  const { tasks, occurrences, weekStart, tz } = args;
  const solvedTasks = tasks.filter((task) => task.status === "completed");
  const solvedOcc = occurrences.filter((item) => item.status === "completed");
  const inWeek = (date: Date | null) => date != null && date >= weekStart;

  const solveSpans: number[] = [];
  for (const task of solvedTasks) {
    if (!task.completedAt) continue;
    const span = minutesBetween(task.createdAt, task.completedAt);
    if (span != null) solveSpans.push(span);
  }
  for (const item of solvedOcc) {
    if (!item.completedAt) continue;
    const span = minutesBetween(item.createdAt, item.completedAt);
    if (span != null) solveSpans.push(span);
  }

  const deltas: number[] = [];
  for (const task of solvedTasks) {
    const due = task.hardDeadline ?? task.attentionDate;
    if (!due || !task.completedAt) continue;
    deltas.push(dueDeltaMinutes(task.completedAt, due, tz));
  }
  for (const item of solvedOcc) {
    if (!item.completedAt) continue;
    deltas.push(dueDeltaMinutes(item.completedAt, item.occurrenceDate, tz));
  }

  let dueEarly = 0;
  let dueOnTime = 0;
  let dueLate = 0;
  for (const delta of deltas) {
    if (delta <= -1) dueEarly += 1;
    else if (delta >= 1) dueLate += 1;
    else dueOnTime += 1;
  }

  const solvedThisWeek =
    solvedTasks.filter((task) => inWeek(task.completedAt)).length +
    solvedOcc.filter((item) => inWeek(item.completedAt)).length;

  return {
    completedThisWeek: solvedThisWeek,
    activeBacklog: args.activeBacklog,
    byBucket: args.byBucket,
    made: tasks.length,
    madeThisWeek: tasks.filter((task) => task.createdAt >= weekStart).length,
    solved: solvedTasks.length + solvedOcc.length,
    solvedThisWeek,
    typicalSolveMinutes: median(solveSpans),
    dueCompared: deltas.length,
    dueEarly,
    dueOnTime,
    dueLate,
    dueMedianMinutes: median(deltas),
  };
}
