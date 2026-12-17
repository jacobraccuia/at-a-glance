import { Router } from "express";
import { z } from "zod";
import { prisma } from "../db/client.js";
import { requireAuth } from "../middleware/requireAuth.js";
import type { Prisma } from "@prisma/client";
import { logTaskEvent } from "../lib/taskEvents.js";
import { completePrep, isRunning, prepResultSchema, serializePrep, stepTaskFields } from "../lib/prep/prep.js";

/** Prep for one task: GET reads both versions, POST starts one. */
export const prepRouter = Router();
prepRouter.use(requireAuth);

const startSchema = z.object({
  mode: z.enum(["short", "full"]),
  context: z.string().max(1000).nullish(),
});

async function readPreps(taskId: string) {
  const [preps, task] = await Promise.all([
    prisma.taskPrep.findMany({ where: { taskId } }),
    prisma.task.findUnique({ where: { id: taskId }, select: { notes: true } }),
  ]);
  return {
    short: serializePrep(preps.find((p) => p.mode === "short") ?? null),
    full: serializePrep(preps.find((p) => p.mode === "full") ?? null),
    notes: task?.notes ?? null,
  };
}

prepRouter.get("/:id/prep", async (req, res) => {
  const userId = req.session.userId!;
  const task = await prisma.task.findFirst({ where: { id: req.params.id, userId }, select: { id: true } });
  if (!task) return res.status(404).json({ error: "Task not found" });
  res.json(await readPreps(task.id));
});

prepRouter.post("/:id/prep", async (req, res) => {
  const parsed = startSchema.safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: parsed.error.flatten() });
  const userId = req.session.userId!;
  const task = await prisma.task.findFirst({ where: { id: req.params.id, userId }, select: { id: true } });
  if (!task) return res.status(404).json({ error: "Task not found" });

  const { mode } = parsed.data;
  const context = parsed.data.context?.trim() || null;
  const existing = await prisma.taskPrep.findUnique({ where: { taskId_mode: { taskId: task.id, mode } } });
  if (isRunning(existing) && existing!.context === context) {
    return res.status(202).json(await readPreps(task.id));
  }

  const prep = await prisma.taskPrep.upsert({
    where: { taskId_mode: { taskId: task.id, mode } },
    create: { taskId: task.id, userId, mode, context, status: "running" },
    update: { context, status: "running", error: null, result: undefined },
  });
  // Research runs after the reply. The apps poll GET until it is done.
  void completePrep(prep.id).catch(async (error) => {
    console.error("[prep] failed", error instanceof Error ? error.message : error);
    await prisma.taskPrep
      .update({ where: { id: prep.id }, data: { status: "failed", error: "Prep failed. Try again." } })
      .catch(() => undefined);
  });
  res.status(202).json(await readPreps(task.id));
});

const stepSchema = z.object({
  mode: z.enum(["short", "full"]),
  index: z.number().int().min(0).max(100),
});

/** Turn one step of a finished Prep into its own task, next to the task it came from. */
prepRouter.post("/:id/prep/steps", async (req, res) => {
  const parsed = stepSchema.safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: parsed.error.flatten() });
  const userId = req.session.userId!;
  const parent = await prisma.task.findFirst({ where: { id: req.params.id, userId } });
  if (!parent) return res.status(404).json({ error: "Task not found" });
  const prep = await prisma.taskPrep.findUnique({ where: { taskId_mode: { taskId: parent.id, mode: parsed.data.mode } } });
  const result = prep?.status === "done" ? prepResultSchema.safeParse(prep.result) : null;
  if (!prep || !result?.success) return res.status(404).json({ error: "No finished Prep for this task" });
  const step = result.data.steps[parsed.data.index];
  if (!step) return res.status(404).json({ error: "Step not found" });

  const added = result.data.added ?? [];
  if (added.includes(parsed.data.index)) {
    return res.status(409).json({ error: "That step is already a task" });
  }
  const fields = stepTaskFields(step, parent.title);
  const task = await prisma.$transaction(async (tx) => {
    const created = await tx.task.create({
      data: {
        userId,
        bucketId: parent.bucketId,
        goalId: parent.goalId,
        title: fields.title,
        notes: fields.notes,
        origin: "assistant",
        attentionDate: parent.attentionDate,
      },
    });
    await logTaskEvent(tx, { taskId: created.id, userId, type: "created", payload: { title: created.title, fromPrep: parent.id } });
    await tx.taskPrep.update({
      where: { id: prep.id },
      data: { result: { ...(prep.result as object), added: [...added, parsed.data.index] } as Prisma.InputJsonValue },
    });
    return created;
  });
  res.status(201).json({ task, ...(await readPreps(parent.id)) });
});
