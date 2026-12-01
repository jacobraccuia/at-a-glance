import { prisma } from "../../db/client.js";
import { decryptSecret } from "./crypto.js";
import { krispAdapter } from "./krisp/adapter.js";
import { KrispApiError } from "./krisp/client.js";
import { estimateExtractionUsd, extractCandidates, quoteInSource } from "./extraction.js";
import { decidePublication, resolvePolicy, parseExclusionRules } from "./policy.js";
import { createNotice, publishCandidateToTask } from "./publish.js";
import { backoffMs, claimNextJob, finishJob, scheduleRetry } from "./queue.js";
import { isExcludedByContent, isExcludedByMetadata } from "./scope.js";
import { upsertCandidateFromDraft } from "./reconcile.js";

let timer: NodeJS.Timeout | null = null;
let running = false;

export function startIntegrationWorker(intervalMs = 5_000) {
  if (timer || process.env.NODE_ENV === "test") return;
  timer = setInterval(() => {
    void tick();
  }, intervalMs);
}

export function stopIntegrationWorker() {
  if (timer) clearInterval(timer);
  timer = null;
}

export async function tick() {
  if (running) return;
  running = true;
  try {
    const job = await claimNextJob();
    if (!job) return;
    await processJob(job);
  } catch (error) {
    const { safeLogDetail } = await import("./disclosure.js");
    console.error("integration worker tick failed", safeLogDetail(error instanceof Error ? error.message : "unknown"));
  } finally {
    running = false;
  }
}

type Claimed = NonNullable<Awaited<ReturnType<typeof claimNextJob>>>;

async function processJob(job: Claimed) {
  const connection = job.connection;
  if (!connection.enabled || connection.paused || connection.mode === "off") {
    await finishJob(job.id, "failed", { errorCategory: "paused", errorMessage: "Connection paused or off" });
    return;
  }

  const policy = resolvePolicy({
    connectionProcessingEnabled: connection.processingEnabled,
    allowSharedMeetings: connection.allowSharedMeetings,
    connectionPolicies: connection.policies,
    organizationPolicies: connection.organization?.policies ?? [],
  });

  if (!policy.processingAllowed) {
    await finishJob(job.id, "failed", { errorCategory: "processing_disabled", errorMessage: "Processing permission is off" });
    return;
  }

  if (!connection.apiKeyCiphertext || !connection.apiKeyIv || !connection.apiKeyTag) {
    await finishJob(job.id, "failed", { errorCategory: "credential", errorMessage: "Missing API key" });
    return;
  }

  let apiKey: string;
  try {
    apiKey = decryptSecret({
      ciphertext: connection.apiKeyCiphertext,
      iv: connection.apiKeyIv,
      tag: connection.apiKeyTag,
    });
  } catch {
    await finishJob(job.id, "failed", { errorCategory: "credential", errorMessage: "Cannot decrypt API key" });
    return;
  }

  const monthlyCap = connection.monthlyBudgetUsd ?? Number(process.env.INTEGRATION_MONTHLY_BUDGET_USD ?? "25");
  const spent = await prisma.processingJob.aggregate({
    where: {
      connectionId: connection.id,
      createdAt: { gte: new Date(new Date().getFullYear(), new Date().getMonth(), 1) },
    },
    _sum: { estimatedUsd: true },
  });
  if ((spent._sum.estimatedUsd ?? 0) >= monthlyCap) {
    await finishJob(job.id, "retry_scheduled", { errorCategory: "budget_paused", errorMessage: "Monthly budget reached" });
    await scheduleRetry(job.id, "budget_paused", "Monthly budget reached", 60 * 60_000);
    return;
  }

  try {
    const meta = await krispAdapter.fetchMetadata(apiKey, job.source.providerObjectId);
    if (meta.stillProcessing) {
      await prisma.sourceRecord.update({
        where: { id: job.sourceId },
        data: { processingState: "waiting_for_content" },
      });
      await scheduleRetry(job.id, "waiting_for_content", "Meeting still processing", backoffMs(job.attempts, "waiting_for_content"), "waiting_for_content");
      return;
    }

    if (meta.ownership && meta.ownership !== "owned" && !policy.allowSharedMeetings) {
      await prisma.sourceRecord.update({
        where: { id: job.sourceId },
        data: { processingState: "excluded", exclusionState: "shared_not_allowed", eligibleTitle: null },
      });
      await finishJob(job.id, "excluded", { errorCategory: "excluded", errorMessage: "Shared meeting not allowed" });
      return;
    }

    if (isExcludedByMetadata(meta.title, policy.exclusionRules)) {
      await excludeSource(job.sourceId, "excluded_by_metadata");
      await finishJob(job.id, "excluded", { errorCategory: "excluded", errorMessage: "Excluded by metadata" });
      return;
    }

    const content = await krispAdapter.fetchContent(apiKey, job.source.providerObjectId);
    if (content.stillProcessing) {
      await scheduleRetry(job.id, "waiting_for_content", "Content not ready", backoffMs(job.attempts, "waiting_for_content"), "waiting_for_content");
      return;
    }

    if (isExcludedByContent(`${content.title ?? ""}\n${content.notesText}\n${content.transcriptText}`, policy.exclusionRules)) {
      await excludeSource(job.sourceId, "excluded_by_content");
      await finishJob(job.id, "excluded", { errorCategory: "excluded", errorMessage: "Excluded by content" });
      return;
    }

    if (job.contentHash && content.contentHash && job.contentHash === content.contentHash) {
      const prior = await prisma.processingJob.findFirst({
        where: {
          sourceId: job.sourceId,
          contentHash: content.contentHash,
          pipelineVersion: job.pipelineVersion,
          state: "processed",
          id: { not: job.id },
        },
      });
      if (prior) {
        await finishJob(job.id, "processed", { coverage: "full", contentHash: content.contentHash });
        return;
      }
    }

    const prefs = await prisma.userPreferences.findUnique({ where: { userId: connection.userId } });
    const maps = await prisma.identityMapping.findMany({ where: { userId: connection.userId, verified: true } });
    const identityNames = [
      ...maps.flatMap((m) => [m.displayName, ...m.aliases]),
    ];

    const extracted = await extractCandidates({
      transcriptText: content.transcriptText,
      notesText: content.notesText,
      identityNames,
      meetingStartedAt: content.startedAt,
      timezone: prefs?.timezone ?? "UTC",
    });

    if (!extracted.ok) {
      const category = extracted.error.includes("INTEGRATION_MODEL") || extracted.error.includes("OPENAI")
        ? "credential"
        : extracted.error === "invalid_model_output"
          ? "invalid_model_output"
          : "transient";
      if (category === "credential" || category === "invalid_model_output") {
        await finishJob(job.id, "failed", { errorCategory: category, errorMessage: extracted.error });
        return;
      }
      await scheduleRetry(job.id, category, extracted.error, backoffMs(job.attempts, category));
      return;
    }

    const cost = estimateExtractionUsd(extracted.inputTokens, extracted.outputTokens);
    const perMeeting = connection.perMeetingBudgetUsd ?? Number(process.env.INTEGRATION_PER_MEETING_BUDGET_USD ?? "1");
    if (cost > perMeeting) {
      await finishJob(job.id, "failed", { errorCategory: "budget_paused", errorMessage: "Per-meeting budget exceeded", estimatedUsd: cost });
      return;
    }

    const sourceText = `${content.notesText}\n${content.transcriptText}`;
    let createdForNotice = 0;

    for (const raw of extracted.data.candidates) {
      if (raw.evidenceQuote && !quoteInSource(raw.evidenceQuote, sourceText)) {
        continue;
      }
      const draft = {
        title: raw.title,
        nextStep: raw.nextStep,
        contact: raw.contact,
        group: raw.group,
        ownershipConfidence: raw.ownershipConfidence,
        ownershipNote: raw.ownershipNote,
        ownerName: raw.ownerName,
        personalOwner: raw.personalOwner,
        priority: raw.priority,
        priorityBasis: raw.priorityBasis,
        dueText: raw.dueText,
        deadlineType: raw.deadlineType,
        evidenceQuote: raw.evidenceQuote,
        speakerLabel: raw.speakerLabel,
        containsRestrictedHint: Boolean(raw.containsRestrictedHint),
      };
      const preview = decidePublication(draft, policy);
      const candidate = await upsertCandidateFromDraft({
        userId: connection.userId,
        sourceId: job.sourceId,
        jobId: job.id,
        draft,
        preview,
      });

      if (
        connection.mode === "live" &&
        connection.legacyWriterRetired &&
        preview.outcome === "publish" &&
        policy.automaticPublish
      ) {
        const published = await publishCandidateToTask({
          userId: connection.userId,
          candidateId: candidate.id,
          sourceId: job.sourceId,
          preview,
          legacyExternalId: candidate.legacyExternalId,
          actor: "system",
          reason: preview.reason,
        });
        if (published.ok && published.created) createdForNotice += 1;
      } else if (preview.outcome === "review" || preview.outcome === "keep_restricted") {
        createdForNotice += 1;
      }
    }

    await prisma.sourceRecord.update({
      where: { id: job.sourceId },
      data: {
        processingState: "processed",
        contentHash: content.contentHash,
        coverage: "full",
        eligibleTitle: meta.title ?? content.title ?? null,
        startedAt: content.startedAt ? new Date(content.startedAt) : null,
        sourceLink: null,
      },
    });

    await finishJob(job.id, "processed", {
      coverage: "full",
      contentHash: content.contentHash,
      inputTokens: extracted.inputTokens,
      outputTokens: extracted.outputTokens,
      estimatedUsd: cost,
      modelId: extracted.modelId,
    });

    await prisma.integrationConnection.update({
      where: { id: connection.id },
      data: { lastSuccessAt: new Date(), health: "ok" },
    });

    if (connection.mode !== "shadow" && createdForNotice > 0) {
      await createNotice({
        userId: connection.userId,
        connectionId: connection.id,
        kind: "meeting_processed",
        title: `${createdForNotice} meeting item${createdForNotice === 1 ? "" : "s"} ready`,
        dedupeKey: `processed:${job.sourceId}:${content.contentHash}`,
      });
    }
  } catch (error) {
    if (error instanceof KrispApiError && error.status === 429) {
      await scheduleRetry(job.id, "rate_limit", error.message, error.retryAfterMs ?? backoffMs(job.attempts, "rate_limit"));
      return;
    }
    const message = error instanceof Error ? error.message : "unknown";
    if (/expired|revoked|not valid|401/i.test(message)) {
      await finishJob(job.id, "failed", { errorCategory: "credential", errorMessage: message });
      await prisma.integrationConnection.update({
        where: { id: connection.id },
        data: { health: "credential_failed" },
      });
      await createNotice({
        userId: connection.userId,
        connectionId: connection.id,
        kind: "credential_failed",
        title: "Krisp credentials need attention",
        dedupeKey: `credential:${connection.id}`,
      });
      return;
    }
    await scheduleRetry(job.id, "transient", message, backoffMs(job.attempts, "transient"));
  }
}

async function excludeSource(sourceId: string, reason: string) {
  await prisma.sourceRecord.update({
    where: { id: sourceId },
    data: {
      processingState: "excluded",
      exclusionState: reason,
      eligibleTitle: null,
      sourceLink: null,
      contentHash: null,
      coverage: "none",
    },
  });
  await prisma.candidate.deleteMany({ where: { sourceId } });
}

// Used by tests without the interval.
export { processJob as processIntegrationJob };
