import { Router } from "express";
import { prisma } from "../db/client.js";
import { requireAuth } from "../middleware/requireAuth.js";
import { buildPulse } from "../lib/stats/pulse.js";
import { getCurrentDateInTimeZone, startOfDayInTimeZone, addDaysToDateString, validTimeZone } from "../lib/timezone.js";

export const statsRouter = Router();
statsRouter.use(requireAuth);

statsRouter.get("/", async (req, res) => {
  const userId = req.session.userId!;
  const prefs = await prisma.userPreferences.findUnique({ where: { userId } });
  const asked = typeof req.query.tz === "string" ? req.query.tz : "";
  const stored = prefs?.timezone ?? "UTC";
  const tz = validTimeZone(asked) ? asked : stored;
  const today = getCurrentDateInTimeZone(tz);
  const weekStartStr = addDaysToDateString(today, -6);
  const weekStart = startOfDayInTimeZone(weekStartStr, tz);

  const [tasks, occurrences] = await Promise.all([
    prisma.task.findMany({
      where: { userId },
      select: {
        status: true,
        createdAt: true,
        completedAt: true,
        attentionDate: true,
        hardDeadline: true,
        bucketId: true,
      },
    }),
    prisma.taskOccurrence.findMany({
      where: { task: { userId } },
      select: { status: true, createdAt: true, completedAt: true, occurrenceDate: true },
    }),
  ]);

  const byBucket = new Map<string | null, number>();
  let activeBacklog = 0;
  for (const task of tasks) {
    if (task.status === "active") activeBacklog += 1;
    if (task.status === "dropped") continue;
    byBucket.set(task.bucketId, (byBucket.get(task.bucketId) ?? 0) + 1);
  }

  res.json(
    buildPulse({
      tasks,
      occurrences,
      weekStart,
      tz,
      activeBacklog,
      byBucket: [...byBucket.entries()].map(([bucketId, count]) => ({ bucketId, count })),
    })
  );
});
