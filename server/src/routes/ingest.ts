import { Prisma } from "@prisma/client";
import { Router } from "express";
import { z } from "zod";
import { prisma } from "../db/client.js";
import { logTaskEvent } from "../lib/taskEvents.js";
import { requireIngestAuth } from "../middleware/requireIngestAuth.js";

export const ingestRouter = Router();

const WORK_BUCKET_NAME = "Work";
const WORK_BUCKET_COLOR = "#3D6B8C";

const itemSchema = z.object({
  externalId: z.string().regex(/^MT-\d{1,6}$/),
  title: z.string().trim().min(1).max(500),
  notes: z.string().max(5000).optional(),
});

const bodySchema = z.object({
  tasks: z.array(itemSchema).max(100),
});

async function ensureWorkBucket(userId: string) {
  const open = await prisma.bucket.findMany({
    where: { userId, archivedAt: null },
    orderBy: { createdAt: "asc" },
  });
  const existing = open.find((bucket) => bucket.name.trim().toLowerCase() === "work");
  if (existing) return existing;

  const maxSort = await prisma.bucket.aggregate({
    where: { userId },
    _max: { sortOrder: true },
  });
  return prisma.bucket.create({
    data: {
      userId,
      name: WORK_BUCKET_NAME,
      color: WORK_BUCKET_COLOR,
      sortOrder: (maxSort._max.sortOrder ?? -1) + 1,
    },
  });
}

function isUniqueConflict(err: unknown): boolean {
  return err instanceof Prisma.PrismaClientKnownRequestError && err.code === "P2002";
}

ingestRouter.post("/meetings", requireIngestAuth, async (req, res) => {
  const parsed = bodySchema.safeParse(req.body);
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }

  const userId = req.ingestUserId!;
  if (parsed.data.tasks.length === 0) {
    await prisma.ingestToken.update({
      where: { id: req.ingestTokenId! },
      data: { lastUsedAt: new Date() },
    });
    return res.json({ results: [] });
  }

  const bucket = await ensureWorkBucket(userId);
  const results: { externalId: string; taskId: string; result: "created" | "exists" }[] = [];

  for (const item of parsed.data.tasks) {
    const existing = await prisma.task.findFirst({
      where: { userId, externalKey: item.externalId },
    });
    if (existing) {
      results.push({ externalId: item.externalId, taskId: existing.id, result: "exists" });
      continue;
    }

    try {
      const task = await prisma.$transaction(async (tx) => {
        const created = await tx.task.create({
          data: {
            userId,
            bucketId: bucket.id,
            title: item.title,
            notes: item.notes,
            origin: "import",
            status: "active",
            externalKey: item.externalId,
          },
        });
        await logTaskEvent(tx, {
          taskId: created.id,
          userId,
          type: "created",
          payload: { source: "meeting-ingest", externalId: item.externalId },
        });
        return created;
      });
      results.push({ externalId: item.externalId, taskId: task.id, result: "created" });
    } catch (err) {
      if (!isUniqueConflict(err)) throw err;
      const again = await prisma.task.findFirst({
        where: { userId, externalKey: item.externalId },
      });
      if (!again) throw err;
      results.push({ externalId: item.externalId, taskId: again.id, result: "exists" });
    }
  }

  await prisma.ingestToken.update({
    where: { id: req.ingestTokenId! },
    data: { lastUsedAt: new Date() },
  });

  res.json({ results });
});
