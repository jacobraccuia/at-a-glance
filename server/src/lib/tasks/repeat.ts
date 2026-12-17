// One place that turns a repeat spec into a RecurrenceRule plus the
// TaskOccurrence rows Today and Upcoming read. Quick capture, the typed
// assistant and the live assistant all use it.
import type { PrismaClient } from "@prisma/client";
import { generateOccurrenceDates, type RecurrenceRuleInput } from "../recurrence.js";
import { addDaysToDateString } from "../timezone.js";
import type { RepeatSpec } from "../repeatPhrase.js";

export const OCCURRENCE_HORIZON_DAYS = 90;

type Db = Pick<PrismaClient, "recurrenceRule" | "task" | "taskOccurrence">;

function iso(date: Date): string {
  return date.toISOString().slice(0, 10);
}

function midnight(day: string): Date {
  return new Date(`${day}T00:00:00.000Z`);
}

export function ruleInput(rule: {
  frequency: string;
  interval: number;
  byWeekday: number[];
  byMonthday: number | null;
  bySetPos?: number | null;
  startDate: Date;
  endDate: Date | null;
}): RecurrenceRuleInput {
  return {
    frequency: rule.frequency as RecurrenceRuleInput["frequency"],
    interval: rule.interval,
    byWeekday: rule.byWeekday,
    byMonthday: rule.byMonthday,
    bySetPos: rule.bySetPos ?? null,
    startDate: iso(rule.startDate),
    endDate: rule.endDate ? iso(rule.endDate) : null,
  };
}

/** Writes pending occurrence rows for [fromISO, toISO]. Existing rows are left alone. */
export async function materializeRange(db: Db, taskId: string, rule: RecurrenceRuleInput, fromISO: string, toISO: string) {
  const dates = generateOccurrenceDates(rule, fromISO, toISO);
  for (const day of dates) {
    await db.taskOccurrence.upsert({
      where: { taskId_occurrenceDate: { taskId, occurrenceDate: midnight(day) } },
      update: {},
      create: { taskId, occurrenceDate: midnight(day) },
    });
  }
  return dates;
}

/** Makes an existing task repeat, starting today. */
export async function attachRepeatRule(db: Db, taskId: string, spec: RepeatSpec, todayISO: string): Promise<void> {
  const rule = await db.recurrenceRule.create({
    data: {
      frequency: spec.frequency,
      interval: 1,
      byWeekday: spec.byWeekday,
      byMonthday: spec.byMonthday,
      bySetPos: spec.bySetPos,
      startDate: midnight(todayISO),
    },
  });
  await db.task.update({
    where: { id: taskId },
    data: { recurrenceRuleId: rule.id, status: "active", attentionDate: null },
  });
  await materializeRange(db, taskId, ruleInput(rule), todayISO, addDaysToDateString(todayISO, OCCURRENCE_HORIZON_DAYS));
}

/**
 * Rows are written 90 days ahead when a repeat is set, so a monthly task
 * would run out after three months. This keeps every open repeating task of
 * the user filled 90 days ahead. It only writes past the newest row, so a
 * skipped or deleted day is not brought back.
 */
export async function topUpOccurrences(db: Db, userId: string, todayISO: string): Promise<void> {
  const horizon = addDaysToDateString(todayISO, OCCURRENCE_HORIZON_DAYS);
  const tasks = await db.task.findMany({
    where: { userId, status: "active", archivedAt: null, recurrenceRuleId: { not: null } },
    select: {
      id: true,
      recurrenceRule: true,
      occurrences: { select: { occurrenceDate: true }, orderBy: { occurrenceDate: "desc" }, take: 1 },
    },
  });
  for (const task of tasks) {
    if (!task.recurrenceRule) continue;
    const last = task.occurrences[0] ? iso(task.occurrences[0].occurrenceDate) : null;
    // Already filled far enough ahead: the usual case, and no writes.
    if (last && addDaysToDateString(last, 30) >= horizon) continue;
    const from = last && last >= todayISO ? addDaysToDateString(last, 1) : todayISO;
    await materializeRange(db, task.id, ruleInput(task.recurrenceRule), from, horizon);
  }
}
