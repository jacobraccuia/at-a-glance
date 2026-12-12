import { randomUUID } from "node:crypto";
import { prisma } from "../../db/client.js";
import type { ProcessingState } from "@prisma/client";

// v2: owner filter no longer drops items with no owner named. Recent v1 results are redone once.
export const PIPELINE_VERSION = "integrations-v2";
export const PROMPT_VERSION = "extract-v1";
const LEASE_MS = 5 * 60 * 1000;

export async function enqueueSourceJob(input: {
  connectionId: string;
  sourceId: string;
  contentHash?: string | null;
  state?: ProcessingState;
}) {
  const existing = await prisma.processingJob.findFirst({
    where: {
      sourceId: input.sourceId,
      contentHash: input.contentHash ?? null,
      pipelineVersion: PIPELINE_VERSION,
      state: { in: ["queued", "processing", "waiting_for_content", "retry_scheduled", "received"] },
    },
  });
  if (existing) return existing;

  return prisma.processingJob.create({
    data: {
      connectionId: input.connectionId,
      sourceId: input.sourceId,
      contentHash: input.contentHash ?? null,
      pipelineVersion: PIPELINE_VERSION,
      promptVersion: PROMPT_VERSION,
      state: input.state ?? "queued",
      nextRunAt: new Date(),
    },
  });
}

export async function claimNextJob(workerId = randomUUID()) {
  const now = new Date();
  return prisma.$transaction(async (tx) => {
    const rows = await tx.$queryRaw<Array<{ id: string }>>`
      SELECT id FROM "ProcessingJob"
      WHERE (
        ("state" IN ('queued', 'retry_scheduled', 'waiting_for_content') AND "nextRunAt" <= ${now})
        OR ("state" = 'processing' AND "leaseExpiresAt" IS NOT NULL AND "leaseExpiresAt" < ${now})
      )
      ORDER BY "nextRunAt" ASC
      FOR UPDATE SKIP LOCKED
      LIMIT 1
    `;
    const id = rows[0]?.id;
    if (!id) return null;
    const leaseExpiresAt = new Date(Date.now() + LEASE_MS);
    return tx.processingJob.update({
      where: { id },
      data: {
        state: "processing",
        leaseOwner: workerId,
        leaseExpiresAt,
        attempts: { increment: 1 },
      },
      include: {
        source: true,
        connection: { include: { policies: true, organization: { include: { policies: true } } } },
      },
    });
  });
}

export async function scheduleRetry(
  jobId: string,
  category: string,
  message: string,
  delayMs: number,
  state: ProcessingState = "retry_scheduled"
) {
  const jitter = Math.floor(Math.random() * Math.max(250, delayMs * 0.2));
  return prisma.processingJob.update({
    where: { id: jobId },
    data: {
      state,
      errorCategory: category,
      errorMessage: message.slice(0, 500),
      leaseOwner: null,
      leaseExpiresAt: null,
      nextRunAt: new Date(Date.now() + delayMs + jitter),
    },
  });
}

export async function finishJob(
  jobId: string,
  state: ProcessingState,
  extra: {
    errorCategory?: string | null;
    errorMessage?: string | null;
    coverage?: string | null;
    inputTokens?: number;
    outputTokens?: number;
    estimatedUsd?: number;
    modelId?: string | null;
    contentHash?: string | null;
  } = {}
) {
  return prisma.processingJob.update({
    where: { id: jobId },
    data: {
      state,
      leaseOwner: null,
      leaseExpiresAt: null,
      finishedAt: ["processed", "excluded", "failed", "needs_review"].includes(state) ? new Date() : null,
      errorCategory: extra.errorCategory ?? null,
      errorMessage: extra.errorMessage ?? null,
      coverage: extra.coverage ?? undefined,
      inputTokens: extra.inputTokens,
      outputTokens: extra.outputTokens,
      estimatedUsd: extra.estimatedUsd,
      modelId: extra.modelId,
      contentHash: extra.contentHash === undefined ? undefined : extra.contentHash,
    },
  });
}

export function backoffMs(attempts: number, category: string): number {
  if (category === "rate_limit") return Math.min(15 * 60_000, 30_000 * 2 ** Math.min(attempts, 5));
  if (category === "waiting_for_content") return Math.min(30 * 60_000, 60_000 * 2 ** Math.min(attempts, 4));
  return Math.min(60 * 60_000, 5_000 * 2 ** Math.min(attempts, 6));
}
