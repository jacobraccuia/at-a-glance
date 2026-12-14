import { prisma } from "../../db/client.js";
import { logTaskEvent } from "../taskEvents.js";
import type { PublishPreview } from "./policy.js";
import { defaultsForSource, placementFor } from "./taskDefaults.js";

export async function publishCandidateToTask(input: {
  userId: string;
  candidateId: string;
  sourceId: string;
  preview: PublishPreview;
  legacyExternalId?: string | null;
  actor: "user" | "system";
  reason: string;
}) {
  const candidate = await prisma.candidate.findFirst({
    where: { id: input.candidateId, userId: input.userId },
  });
  if (!candidate) return { ok: false as const, status: 404, error: "Not found" };
  if (candidate.reviewState === "published" && candidate.status === "open") {
    const link = await prisma.taskSourceLink.findFirst({
      where: { candidateId: candidate.id, userId: input.userId },
    });
    if (link) return { ok: true as const, taskId: link.taskId, created: false };
  }

  if (input.legacyExternalId) {
    const existing = await prisma.task.findFirst({
      where: { userId: input.userId, externalKey: input.legacyExternalId },
    });
    if (existing) {
      await prisma.taskSourceLink.upsert({
        where: { taskId_sourceId: { taskId: existing.id, sourceId: input.sourceId } },
        create: {
          userId: input.userId,
          taskId: existing.id,
          sourceId: input.sourceId,
          candidateId: candidate.id,
        },
        update: { candidateId: candidate.id },
      });
      await prisma.candidate.update({
        where: { id: candidate.id },
        data: {
          reviewState: "published",
          publicationOutcome: "publish",
          publishedTitle: input.preview.title,
          publishedNextStep: input.preview.nextStep,
          publishedContact: input.preview.contact,
          publishedDescription: null,
          version: { increment: 1 },
        },
      });
      return { ok: true as const, taskId: existing.id, created: false };
    }
  }

  const placement = await placementFor(input.userId, await defaultsForSource(input.sourceId));
  const notes = [input.preview.nextStep ? `Next: ${input.preview.nextStep}` : null, input.preview.contact ? `Contact: ${input.preview.contact}` : null]
    .filter(Boolean)
    .join("\n")
    .slice(0, 5000) || null;

  const task = await prisma.$transaction(async (tx) => {
    const created = await tx.task.create({
      data: {
        userId: input.userId,
        bucketId: placement.bucketId,
        hardDeadline: placement.hardDeadline,
        deadlineSource: placement.hardDeadline ? "inferred" : null,
        title: input.preview.title.slice(0, 500),
        notes,
        origin: "import",
        status: "active",
        externalKey: input.legacyExternalId ?? null,
      },
    });
    await logTaskEvent(tx, {
      taskId: created.id,
      userId: input.userId,
      type: "created",
      payload: { source: "integration-publish", candidateId: candidate.id },
    });
    await tx.taskSourceLink.create({
      data: {
        userId: input.userId,
        taskId: created.id,
        sourceId: input.sourceId,
        candidateId: candidate.id,
      },
    });
    await tx.candidate.update({
      where: { id: candidate.id },
      data: {
        reviewState: "published",
        publicationOutcome: "publish",
        publishedTitle: input.preview.title,
        publishedNextStep: input.preview.nextStep,
        publishedContact: input.preview.contact,
        publishedDescription: null,
        version: { increment: 1 },
      },
    });
    await tx.publicationAudit.create({
      data: {
        userId: input.userId,
        candidateId: candidate.id,
        actor: input.actor,
        field: "publication",
        newValue: { title: input.preview.title, taskId: created.id },
        reason: input.reason,
      },
    });
    return created;
  });

  return { ok: true as const, taskId: task.id, created: true };
}

export async function createNotice(input: {
  userId: string;
  connectionId?: string | null;
  kind: string;
  title: string;
  body?: string | null;
  dedupeKey: string;
}) {
  return prisma.integrationNotice.upsert({
    where: { userId_dedupeKey: { userId: input.userId, dedupeKey: input.dedupeKey } },
    create: {
      userId: input.userId,
      connectionId: input.connectionId ?? null,
      kind: input.kind,
      title: input.title.slice(0, 200),
      body: input.body?.slice(0, 500) ?? null,
      dedupeKey: input.dedupeKey,
    },
    update: {
      title: input.title.slice(0, 200),
      body: input.body?.slice(0, 500) ?? null,
      seenAt: null,
    },
  });
}
