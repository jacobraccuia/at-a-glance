import { Router } from "express";
import { z } from "zod";
import { Prisma } from "@prisma/client";
import { prisma } from "../../db/client.js";
import { requireAuth } from "../../middleware/requireAuth.js";
import {
  credentialsConfigured,
  encryptSecret,
  generateWebhookSecret,
  hashSecret,
} from "../../lib/integrations/crypto.js";
import { krispAdapter } from "../../lib/integrations/krisp/adapter.js";
import { usableSecret } from "../../lib/integrations/mail/token.js";
import { connectionForUser, requireConnectionOwnerOrAdmin, canReadEvidence, candidateForUser } from "../../lib/integrations/authz.js";
import { scanHistory } from "../../lib/integrations/discover.js";
import { publishCandidateToTask, createNotice, addMeetingLineAsTask, dismissMeetingLine, stringList } from "../../lib/integrations/publish.js";
import { completeTask } from "../../lib/tasks/service.js";
import { evidenceForViewer, isMe, isUsersAction } from "../../lib/integrations/policy.js";
import { identityNamesFor } from "../../lib/integrations/identity.js";
import { KRISP_KEEP_FROM } from "../../lib/timezone.js";
import { MAX_DEFAULT_DUE_DAYS } from "../../lib/integrations/taskDefaults.js";
import { enqueueSourceJob } from "../../lib/integrations/queue.js";

export const connectionsRouter = Router();
connectionsRouter.use(requireAuth);

connectionsRouter.get("/", async (req, res) => {
  const userId = req.session.userId!;
  const rows = await prisma.integrationConnection.findMany({
    where: {
      OR: [{ userId }, { organization: { members: { some: { userId } } } }],
    },
    orderBy: { createdAt: "desc" },
    select: {
      id: true,
      provider: true,
      enabled: true,
      mode: true,
      paused: true,
      health: true,
      lastEventAt: true,
      lastSuccessAt: true,
      processingEnabled: true,
      automaticIngestion: true,
      legacyWriterRetired: true,
      organizationId: true,
      createdAt: true,
      webhookSecretHash: true,
      apiKeyCiphertext: true,
      defaultBucketId: true,
      defaultDueDays: true,
      policies: {
        select: { publicationMode: true, automaticPublish: true },
        take: 1,
      },
    },
  });
  res.json(rows.map((row) => publicConnection(req, row)));
});

connectionsRouter.post("/krisp", async (req, res) => {
  if (!credentialsConfigured()) {
    return res.status(503).json({ error: "INTEGRATION_CREDENTIAL_KEY is not configured" });
  }
  const userId = req.session.userId!;
  const secret = generateWebhookSecret();
  const connection = await prisma.integrationConnection.create({
    data: {
      userId,
      provider: "krisp",
      mode: "off",
      webhookSecretHash: hashSecret(secret),
      processingEnabled: false,
      automaticIngestion: false,
    },
  });
  await prisma.sourcePolicy.create({
    data: {
      connectionId: connection.id,
      publicationMode: "review",
      processingAllowed: false,
      automaticPublish: false,
      exclusionRules: { titleContains: [] },
    },
  });
  // Seed identity mapping from the account display name; user can edit later.
  const user = await prisma.user.findUnique({ where: { id: userId } });
  if (user?.displayName) {
    await prisma.identityMapping.upsert({
      where: { userId_displayName: { userId, displayName: user.displayName } },
      create: { userId, displayName: user.displayName, verified: true },
      update: {},
    });
  }
  res.status(201).json({
    id: connection.id,
    provider: "krisp",
    webhookUrl: absoluteWebhookUrl(req, connection.id),
    webhookHeader: "Authorization",
    webhookSecret: secret,
    mode: connection.mode,
  });
});

connectionsRouter.post("/:id/rotate-webhook-secret", async (req, res) => {
  const connection = await requireConnectionOwnerOrAdmin(req.session.userId!, req.params.id);
  if (!connection) return res.status(404).json({ error: "Not found" });
  const secret = generateWebhookSecret();
  await prisma.integrationConnection.update({
    where: { id: connection.id },
    data: { webhookSecretHash: hashSecret(secret) },
  });
  res.json({
    webhookUrl: absoluteWebhookUrl(req, connection.id),
    webhookHeader: "Authorization",
    webhookSecret: secret,
  });
});

connectionsRouter.post("/:id/api-key", async (req, res) => {
  const parsed = z.object({ apiKey: z.string().min(10).max(300) }).safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: parsed.error.flatten() });
  const connection = await requireConnectionOwnerOrAdmin(req.session.userId!, req.params.id);
  if (!connection) return res.status(404).json({ error: "Not found" });
  if (!credentialsConfigured()) return res.status(503).json({ error: "INTEGRATION_CREDENTIAL_KEY is not configured" });

  const validation = await krispAdapter.validateConnection(parsed.data.apiKey);
  if (!validation.ok) return res.status(400).json({ error: validation.error });

  const sealed = encryptSecret(parsed.data.apiKey);
  await prisma.integrationConnection.update({
    where: { id: connection.id },
    data: {
      apiKeyCiphertext: sealed.ciphertext,
      apiKeyIv: sealed.iv,
      apiKeyTag: sealed.tag,
      health: "key_ok",
    },
  });
  res.json({ ok: true, identity: String(validation.identity) });
});

connectionsRouter.patch("/:id", async (req, res) => {
  const parsed = z
    .object({
      mode: z.enum(["off", "shadow", "live"]).optional(),
      paused: z.boolean().optional(),
      processingEnabled: z.boolean().optional(),
      automaticIngestion: z.boolean().optional(),
      allowSharedMeetings: z.boolean().optional(),
      legacyWriterRetired: z.boolean().optional(),
      publicationMode: z.enum(["review", "automatic"]).optional(),
      automaticPublish: z.boolean().optional(),
      exclusionTitleContains: z.array(z.string()).optional(),
      /// Bucket for tasks this integration creates. Null puts them in Work.
      defaultBucketId: z.string().uuid().nullable().optional(),
      /// Days from the day a task is added to its deadline. Null means no deadline.
      defaultDueDays: z.number().int().min(0).max(MAX_DEFAULT_DUE_DAYS).nullable().optional(),
    })
    .safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: parsed.error.flatten() });

  const connection = await requireConnectionOwnerOrAdmin(req.session.userId!, req.params.id);
  if (!connection) return res.status(404).json({ error: "Not found" });

  if (parsed.data.mode === "live" && !connection.legacyWriterRetired && !parsed.data.legacyWriterRetired) {
    return res.status(409).json({ error: "Set legacyWriterRetired before live mode" });
  }

  if (parsed.data.defaultBucketId) {
    const bucket = await prisma.bucket.findFirst({
      where: { id: parsed.data.defaultBucketId, userId: req.session.userId!, archivedAt: null },
      select: { id: true },
    });
    if (!bucket) return res.status(400).json({ error: "That bucket is not one of yours" });
  }

  const updated = await prisma.integrationConnection.update({
    where: { id: connection.id },
    data: {
      mode: parsed.data.mode,
      paused: parsed.data.paused,
      processingEnabled: parsed.data.processingEnabled,
      automaticIngestion: parsed.data.automaticIngestion,
      allowSharedMeetings: parsed.data.allowSharedMeetings,
      legacyWriterRetired: parsed.data.legacyWriterRetired,
      defaultBucketId: parsed.data.defaultBucketId,
      defaultDueDays: parsed.data.defaultDueDays,
    },
  });

  let policy = await prisma.sourcePolicy.findFirst({
    where: { connectionId: connection.id },
    select: { id: true, publicationMode: true, automaticPublish: true },
  });
  if (
    policy &&
    (parsed.data.publicationMode !== undefined ||
      parsed.data.automaticPublish !== undefined ||
      parsed.data.exclusionTitleContains !== undefined ||
      parsed.data.processingEnabled !== undefined)
  ) {
    policy = await prisma.sourcePolicy.update({
      where: { id: policy.id },
      data: {
        publicationMode: parsed.data.publicationMode,
        automaticPublish: parsed.data.automaticPublish,
        processingAllowed: parsed.data.processingEnabled ?? undefined,
        exclusionRules:
          parsed.data.exclusionTitleContains !== undefined
            ? { titleContains: parsed.data.exclusionTitleContains }
            : undefined,
      },
      select: { id: true, publicationMode: true, automaticPublish: true },
    });
  }

  res.json(publicConnection(req, updated, policy));
});

connectionsRouter.post("/:id/disconnect", async (req, res) => {
  const connection = await requireConnectionOwnerOrAdmin(req.session.userId!, req.params.id);
  if (!connection) return res.status(404).json({ error: "Not found" });
  await prisma.integrationConnection.update({
    where: { id: connection.id },
    data: {
      enabled: false,
      paused: true,
      mode: "off",
      apiKeyCiphertext: null,
      apiKeyIv: null,
      apiKeyTag: null,
      webhookSecretHash: null,
      health: "disconnected",
    },
  });
  res.json({ ok: true });
});

const discoveryRunning = new Set<string>();

connectionsRouter.post("/:id/discover", async (req, res) => {
  const connection = await requireConnectionOwnerOrAdmin(req.session.userId!, req.params.id);
  if (!connection) return res.status(404).json({ error: "Not found" });
  if (!connection.apiKeyCiphertext || !connection.apiKeyIv || !connection.apiKeyTag) {
    return res.status(400).json({ error: "API key required" });
  }
  if (discoveryRunning.has(connection.id)) {
    return res.json({ ok: true, started: true, already: true });
  }
  const apiKey = await usableSecret(connection);
  const prefs = await prisma.userPreferences.findUnique({ where: { userId: connection.userId } });
  const from = `${KRISP_KEEP_FROM}T00:00:00.000Z`;
  discoveryRunning.add(connection.id);
  void scanHistory(connection.provider, connection.id, apiKey, from, prefs?.timezone ?? "America/Los_Angeles", 4)
    .catch((error) => {
      console.error("discover failed", connection.provider, connection.id, error);
    })
    .finally(() => {
      discoveryRunning.delete(connection.id);
    });
  res.json({ ok: true, started: true });
});

connectionsRouter.get("/candidates", async (req, res) => {
  const userId = req.session.userId!;
  const pendingOnly = req.query.pending === "1" || req.query.pending === "true";
  const rows = await prisma.candidate.findMany({
    where: {
      userId,
      ...(pendingOnly ? { reviewState: "pending", status: "open" as const } : {}),
    },
    orderBy: { updatedAt: "desc" },
    take: 100,
    include: { source: { include: { connection: { select: { provider: true } } } } },
  });
  const names = await identityNamesFor(userId);
  const visible = rows.filter((row) => {
    if (row.reviewState !== "pending" || row.status !== "open") return true;
    return isUsersAction(
      {
        title: row.publishedTitle ?? row.title,
        ownerName: row.ownerName,
        personalOwner: row.personalOwner,
        group: row.group,
      },
      names
    );
  });
  const out = [];
  for (const row of visible) {
    const evidenceAllowed = await canReadEvidence(userId, row.sourceId);
    const evidence = evidenceAllowed ? evidenceForViewer(row.evidence, names) : null;
    out.push({
      id: row.id,
      group: row.group,
      status: row.status,
      reviewState: row.reviewState,
      publicationOutcome: row.publicationOutcome,
      publishedPreview: {
        title: row.publishedTitle ?? row.title,
        nextStep: row.publishedNextStep ?? row.nextStep,
        contact: row.publishedContact,
      },
      sourceId: row.sourceId,
      meetingTitle: row.source.eligibleTitle,
      provider: row.source.connection.provider,
      startedAt: row.source.startedAt,
      ownerName: row.ownerName,
      // Yours when it names you or names no one. Clients skip "For you" on these.
      mine: !cleanOwner(row) || isMe(cleanOwner(row), names),
      ownershipNote: row.ownershipNote,
      speaker: evidence ? speakerOf(evidence) : null,
      people: evidence ? peopleOf(evidence) : [],
      processingState: row.source.processingState,
      evidence,
      legacyExternalId: row.legacyExternalId,
    });
  }
  res.json(out);
});

/** Notes from recent meetings: what was said that is worth remembering but is not a task. */
connectionsRouter.get("/meeting-notes", async (req, res) => {
  const userId = req.session.userId!;
  const sources = await prisma.sourceRecord.findMany({
    where: {
      connection: { userId },
      processingState: "processed",
      exclusionState: null,
      meetingNotes: { not: Prisma.DbNull },
    },
    orderBy: [{ startedAt: "desc" }, { updatedAt: "desc" }],
    take: 20,
    select: { id: true, eligibleTitle: true, startedAt: true, meetingNotes: true, connection: { select: { provider: true } } },
  });
  res.json(
    sources
      .map((source) => ({
        sourceId: source.id,
        provider: source.connection.provider,
        title: source.eligibleTitle,
        startedAt: source.startedAt,
        notes: Array.isArray(source.meetingNotes)
          ? source.meetingNotes.filter((note): note is string => typeof note === "string")
          : [],
      }))
      .filter((source) => source.notes.length > 0)
  );
});

/** How far back Pending looks for meetings with maybes and notes still to scan. */
const REVIEW_DAYS = 21;

/**
 * Meetings with lines still to scan in Pending: maybes (might be your task) and notes.
 * Clients put pending follow-ups under the same meeting by sourceId.
 */
connectionsRouter.get("/meeting-review", async (req, res) => {
  const userId = req.session.userId!;
  const since = new Date(Date.now() - REVIEW_DAYS * 24 * 60 * 60 * 1000);
  const sources = await prisma.sourceRecord.findMany({
    where: {
      connection: { userId },
      processingState: "processed",
      exclusionState: null,
      reviewedAt: null,
      OR: [{ meetingMaybes: { not: Prisma.DbNull } }, { meetingNotes: { not: Prisma.DbNull } }],
      AND: [{ OR: [{ startedAt: { gte: since } }, { startedAt: null, updatedAt: { gte: since } }] }],
    },
    orderBy: [{ startedAt: "desc" }, { updatedAt: "desc" }],
    take: 40,
    select: { id: true, eligibleTitle: true, startedAt: true, meetingNotes: true, meetingMaybes: true, connection: { select: { provider: true } } },
  });
  res.json(
    sources
      .map((source) => ({
        sourceId: source.id,
        provider: source.connection.provider,
        title: source.eligibleTitle,
        startedAt: source.startedAt,
        maybes: stringList(source.meetingMaybes),
        notes: stringList(source.meetingNotes),
      }))
      .filter((source) => source.maybes.length > 0 || source.notes.length > 0)
  );
});

const meetingLineSchema = z.object({
  kind: z.enum(["maybe", "note"]),
  text: z.string().trim().min(1).max(1000),
  title: z.string().trim().min(1).max(500).optional(),
});

/** Add one maybe or note from a meeting as a task. */
connectionsRouter.post("/meeting-review/:sourceId/add", async (req, res) => {
  const parsed = meetingLineSchema.safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: "Pick a line to add." });
  const result = await addMeetingLineAsTask({ userId: req.session.userId!, sourceId: req.params.sourceId, ...parsed.data });
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json({ ok: true, taskId: result.taskId });
});

/** Drop one maybe from a meeting. */
connectionsRouter.post("/meeting-review/:sourceId/dismiss", async (req, res) => {
  const parsed = meetingLineSchema.safeParse(req.body);
  // Notes are kept as the meeting's record, so only maybes can be dismissed one by one.
  if (!parsed.success || parsed.data.kind !== "maybe") return res.status(400).json({ error: "Pick a maybe to dismiss." });
  const ok = await dismissMeetingLine({ userId: req.session.userId!, sourceId: req.params.sourceId, ...parsed.data });
  if (!ok) return res.status(404).json({ error: "Not found" });
  res.json({ ok: true });
});

/**
 * Re-scan a meeting: read it again with the current extractor. New follow-ups, maybes and notes
 * replace the old lists; anything already a task is skipped. Costs one extraction.
 */
connectionsRouter.post("/meeting-review/:sourceId/rescan", async (req, res) => {
  const source = await prisma.sourceRecord.findFirst({
    where: { id: req.params.sourceId, connection: { userId: req.session.userId! }, exclusionState: null },
    select: { id: true, connectionId: true },
  });
  if (!source) return res.status(404).json({ error: "Not found" });
  const job = await enqueueSourceJob({ connectionId: source.connectionId, sourceId: source.id });
  await prisma.sourceRecord.update({ where: { id: source.id }, data: { reviewedAt: null } });
  res.status(202).json({ ok: true, jobId: job.id });
});

/** Hide a meeting: its maybes and notes leave Pending. Notes stay saved on the meeting. */
connectionsRouter.post("/meeting-review/:sourceId/done", async (req, res) => {
  const { count } = await prisma.sourceRecord.updateMany({
    where: { id: req.params.sourceId, connection: { userId: req.session.userId! } },
    data: { reviewedAt: new Date() },
  });
  if (!count) return res.status(404).json({ error: "Not found" });
  res.json({ ok: true });
});

connectionsRouter.get("/:id/sources", async (req, res) => {
  const connection = await connectionForUser(req.session.userId!, req.params.id);
  if (!connection) return res.status(404).json({ error: "Not found" });
  const sources = await prisma.sourceRecord.findMany({
    where: { connectionId: connection.id },
    orderBy: { updatedAt: "desc" },
    take: 100,
  });
  res.json(
    sources.map((source) => ({
      id: source.id,
      providerObjectId: source.providerObjectId,
      processingState: source.processingState,
      coverage: source.coverage,
      exclusionState: source.exclusionState,
      startedAt: source.startedAt,
      // Title only when not excluded.
      title: source.exclusionState ? null : source.eligibleTitle,
      sourceLink: source.exclusionState ? null : source.sourceLink,
    }))
  );
});

connectionsRouter.post("/candidates/:id/decide", async (req, res) => {
  const parsed = z
    .object({
      action: z.enum(["publish", "edit_publish", "complete", "keep_restricted", "dismiss"]),
      title: z.string().min(1).max(500).optional(),
      nextStep: z.string().max(1000).nullable().optional(),
      contact: z.string().max(200).nullable().optional(),
    })
    .safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: parsed.error.flatten() });

  const userId = req.session.userId!;
  const candidate = await candidateForUser(userId, req.params.id);
  if (!candidate) return res.status(404).json({ error: "Not found" });

  if (parsed.data.action === "dismiss") {
    await prisma.candidate.update({
      where: { id: candidate.id },
      data: { status: "dismissed", reviewState: "dismissed", publicationOutcome: "discard", version: { increment: 1 } },
    });
    return res.json({ ok: true });
  }

  if (parsed.data.action === "keep_restricted") {
    await prisma.candidate.update({
      where: { id: candidate.id },
      data: { publicationOutcome: "keep_restricted", reviewState: "kept_restricted", version: { increment: 1 } },
    });
    return res.json({ ok: true });
  }

  const names = await identityNamesFor(userId);
  if (
    !isUsersAction(
      {
        title: candidate.title,
        ownerName: candidate.ownerName,
        personalOwner: candidate.personalOwner,
        group: candidate.group,
      },
      names
    )
  ) {
    return res.status(409).json({ error: "That follow-up is for someone else." });
  }

  const preview = {
    title: parsed.data.title ?? candidate.publishedTitle ?? candidate.title,
    nextStep: parsed.data.nextStep !== undefined ? parsed.data.nextStep : candidate.publishedNextStep,
    contact: parsed.data.contact !== undefined ? parsed.data.contact : candidate.publishedContact,
    description: candidate.publishedDescription,
    outcome: "publish" as const,
    reason: parsed.data.action === "complete" ? "Reviewer marked it already done" : "Reviewer approved publication",
  };

  // The person already reviewed it by tapping Add. Hold only a title that still looks confidential.
  if (parsed.data.action === "publish" && /acquisition|offer|term sheet|confidential/i.test(preview.title)) {
    return res.status(409).json({
      error: "This title looks confidential. Edit it before adding.",
      publishedPreview: preview,
    });
  }

  const result = await publishCandidateToTask({
    userId,
    candidateId: candidate.id,
    sourceId: candidate.sourceId,
    preview,
    legacyExternalId: candidate.legacyExternalId,
    actor: "user",
    reason: preview.reason,
  });
  if (!result.ok) return res.status(result.status).json({ error: result.error });

  // Already done: record the task as completed so it lands in history instead of the board.
  if (parsed.data.action === "complete") {
    const done = await completeTask(userId, result.taskId, "occurrence", "meeting-review");
    if (!done.ok) return res.status(done.status).json({ error: done.error });
    return res.json({ ok: true, taskId: result.taskId });
  }

  await createNotice({
    userId,
    kind: "task_published",
    title: preview.title,
    dedupeKey: `published:${candidate.id}`,
  });
  res.json({ ok: true, taskId: result.taskId });
});

connectionsRouter.get("/notices", async (req, res) => {
  const rows = await prisma.integrationNotice.findMany({
    where: { userId: req.session.userId!, seenAt: null },
    orderBy: { createdAt: "desc" },
    take: 20,
  });
  res.json(rows);
});

connectionsRouter.post("/notices/:id/seen", async (req, res) => {
  const row = await prisma.integrationNotice.findFirst({
    where: { id: req.params.id, userId: req.session.userId! },
  });
  if (!row) return res.status(404).json({ error: "Not found" });
  await prisma.integrationNotice.update({ where: { id: row.id }, data: { seenAt: new Date() } });
  res.json({ ok: true });
});

connectionsRouter.post("/jobs/:id/retry", async (req, res) => {
  const job = await prisma.processingJob.findFirst({
    where: { id: req.params.id, connection: { userId: req.session.userId! } },
  });
  if (!job) return res.status(404).json({ error: "Not found" });
  await prisma.processingJob.update({
    where: { id: job.id },
    data: { state: "queued", nextRunAt: new Date(), errorCategory: null, errorMessage: null, leaseOwner: null, leaseExpiresAt: null },
  });
  res.json({ ok: true });
});

connectionsRouter.delete("/sources/:id", async (req, res) => {
  const userId = req.session.userId!;
  const source = await prisma.sourceRecord.findFirst({
    where: {
      id: req.params.id,
      connection: {
        OR: [{ userId }, { organization: { members: { some: { userId, role: "admin" } } } }],
      },
    },
  });
  if (!source) return res.status(404).json({ error: "Not found" });
  await prisma.$transaction(async (tx) => {
    await tx.candidate.deleteMany({ where: { sourceId: source.id } });
    await tx.taskSourceLink.deleteMany({ where: { sourceId: source.id } });
    await tx.processingJob.deleteMany({ where: { sourceId: source.id } });
    await tx.incomingEvent.deleteMany({ where: { sourceId: source.id } });
    await tx.sourceRecord.delete({ where: { id: source.id } });
  });
  res.status(204).send();
});

connectionsRouter.get("/:id/jobs", async (req, res) => {
  const connection = await connectionForUser(req.session.userId!, req.params.id);
  if (!connection) return res.status(404).json({ error: "Not found" });
  const jobs = await prisma.processingJob.findMany({
    where: {
      connectionId: connection.id,
      OR: [
        { state: { in: ["failed", "retry_scheduled", "waiting_for_content"] } },
        { errorCategory: "budget_paused" },
      ],
    },
    orderBy: { updatedAt: "desc" },
    take: 50,
    select: {
      id: true,
      state: true,
      errorCategory: true,
      errorMessage: true,
      attempts: true,
      estimatedUsd: true,
      modelId: true,
      nextRunAt: true,
      sourceId: true,
    },
  });
  res.json(jobs);
});

function absoluteWebhookUrl(req: { protocol: string; get: (name: string) => string | undefined }, connectionId: string) {
  const host = req.get("host") ?? "localhost";
  const proto = process.env.NODE_ENV === "production" ? "https" : req.protocol;
  return `${proto}://${host}/api/integrations/krisp/webhook/${connectionId}`;
}

type ConnectionRow = {
  id: string;
  provider: string;
  enabled: boolean;
  mode: string;
  paused: boolean;
  health: string;
  lastEventAt: Date | null;
  lastSuccessAt: Date | null;
  processingEnabled: boolean;
  automaticIngestion: boolean;
  legacyWriterRetired: boolean;
  organizationId: string | null;
  createdAt: Date;
  webhookSecretHash?: string | null;
  apiKeyCiphertext?: string | null;
  defaultBucketId?: string | null;
  defaultDueDays?: number | null;
  policies?: { publicationMode: string; automaticPublish: boolean }[];
};

function cleanOwner(row: { personalOwner: string | null; ownerName: string | null }): string | null {
  return row.personalOwner?.trim() || row.ownerName?.trim() || null;
}

function speakerOf(evidence: unknown): string | null {
  if (!evidence || typeof evidence !== "object" || Array.isArray(evidence)) return null;
  const speaker = (evidence as { speaker?: unknown }).speaker;
  return typeof speaker === "string" && speaker.trim() ? speaker : null;
}

function peopleOf(evidence: unknown): string[] {
  if (!evidence || typeof evidence !== "object" || Array.isArray(evidence)) return [];
  const people = (evidence as { people?: unknown }).people;
  if (!Array.isArray(people)) return [];
  return people.filter((name): name is string => typeof name === "string" && name.trim().length > 0).slice(0, 12);
}

function publicConnection(
  req: { protocol: string; get: (name: string) => string | undefined },
  row: ConnectionRow,
  policy?: { publicationMode: string; automaticPublish: boolean } | null
) {
  const chosen = policy ?? row.policies?.[0];
  const delivery = chosen?.publicationMode === "automatic" && chosen.automaticPublish ? "create" : "pending";
  return {
    id: row.id,
    provider: row.provider,
    enabled: row.enabled,
    mode: row.mode,
    paused: row.paused,
    health: row.health,
    lastEventAt: row.lastEventAt,
    lastSuccessAt: row.lastSuccessAt,
    processingEnabled: row.processingEnabled,
    automaticIngestion: row.automaticIngestion,
    legacyWriterRetired: row.legacyWriterRetired,
    organizationId: row.organizationId,
    createdAt: row.createdAt,
    hasWebhookSecret: Boolean(row.webhookSecretHash),
    hasApiKey: Boolean(row.apiKeyCiphertext),
    webhookUrl: absoluteWebhookUrl(req, row.id),
    delivery,
    defaultBucketId: row.defaultBucketId ?? null,
    defaultDueDays: row.defaultDueDays ?? null,
  };
}
