// Where a task from an integration lands, and its deadline. Set per integration in settings.
import { prisma } from "../../db/client.js";
import { ensureWorkBucket } from "../defaultBucket.js";
import { addDaysToDateString, getCurrentDateInTimeZone, startOfDayInTimeZone, validTimeZone } from "../timezone.js";

/** Longest default deadline a person can pick, in days. */
export const MAX_DEFAULT_DUE_DAYS = 60;

export interface IntegrationDefaults {
  defaultBucketId: string | null;
  defaultDueDays: number | null;
}

export interface TaskPlacement {
  bucketId: string;
  hardDeadline: Date | null;
}

/**
 * The bucket and deadline for a new task from an integration.
 * A missing, archived, or someone else's bucket falls back to Work.
 * The deadline is a date with no time, so the apps show "Due Tue".
 */
export async function placementFor(
  userId: string,
  defaults: IntegrationDefaults | null,
  now: Date = new Date()
): Promise<TaskPlacement> {
  let bucketId: string | null = null;
  if (defaults?.defaultBucketId) {
    const bucket = await prisma.bucket.findFirst({
      where: { id: defaults.defaultBucketId, userId, archivedAt: null },
      select: { id: true },
    });
    bucketId = bucket?.id ?? null;
  }
  if (!bucketId) bucketId = (await ensureWorkBucket(userId)).id;

  let hardDeadline: Date | null = null;
  const days = defaults?.defaultDueDays;
  if (typeof days === "number" && days >= 0) {
    const prefs = await prisma.userPreferences.findUnique({ where: { userId }, select: { timezone: true } });
    const tz = prefs?.timezone && validTimeZone(prefs.timezone) ? prefs.timezone : "UTC";
    const today = getCurrentDateInTimeZone(tz, now);
    hardDeadline = startOfDayInTimeZone(addDaysToDateString(today, Math.min(days, MAX_DEFAULT_DUE_DAYS)), tz);
  }
  return { bucketId, hardDeadline };
}

/** Defaults saved on the connection that found this source. */
export async function defaultsForSource(sourceId: string): Promise<IntegrationDefaults | null> {
  const source = await prisma.sourceRecord.findUnique({
    where: { id: sourceId },
    select: { connection: { select: { defaultBucketId: true, defaultDueDays: true } } },
  });
  return source?.connection ?? null;
}

/** Defaults for the person's Krisp connection. The older meeting ingest writes Krisp follow-ups too. */
export async function krispDefaultsFor(userId: string): Promise<IntegrationDefaults | null> {
  return prisma.integrationConnection.findFirst({
    where: { userId, provider: "krisp", health: { not: "disconnected" } },
    orderBy: { createdAt: "desc" },
    select: { defaultBucketId: true, defaultDueDays: true },
  });
}
