import { Prisma } from "@prisma/client";
import { prisma } from "../../db/client.js";
import { adapterFor } from "./adapters.js";
import { usableSecret } from "./mail/token.js";
import { KrispApiError } from "./krisp/client.js";
import { estimateExtractionUsd, extractCandidates, nextStepWithDetails, quoteInSource } from "./extraction.js";
import { decidePublication, resolvePolicy, parseExclusionRules, isUsersAction, isMe } from "./policy.js";
import { identityNamesFor } from "./identity.js";
import { createNotice, publishCandidateToTask } from "./publish.js";
import { backoffMs, claimNextJob, finishJob, scheduleRetry } from "./queue.js";
import { isExcludedByContent, isExcludedByMetadata } from "./scope.js";
import { taskAlreadyTracked, upsertCandidateFromDraft } from "./reconcile.js";
import { duringWorkHours, onOrAfterDay } from "../timezone.js";
import { scanHistory } from "./discover.js";

let timer: NodeJS.Timeout | null = null;
let pollTimer: NodeJS.Timeout | null = null;
let pollSoon: NodeJS.Timeout | null = null;
let running = false;
let polling = false;
const POLL_MS = 30 * 60 * 1000;

export function startIntegrationWorker(intervalMs = 5_000) {
  if (timer || process.env.NODE_ENV === "test") return;
  timer = setInterval(() => {
    void tick();
  }, intervalMs);
  pollSoon = setTimeout(() => {
    void pollKrisp();
  }, 20_000);
  pollTimer = setInterval(() => {
    void pollKrisp();
  }, POLL_MS);
}

export function stopIntegrationWorker() {
  if (timer) clearInterval(timer);
  timer = null;
  if (pollTimer) clearInterval(pollTimer);
  pollTimer = null;
  if (pollSoon) clearTimeout(pollSoon);
  pollSoon = null;
}

async function pollKrisp() {
  if (polling) return;
  polling = true;
  try {
    if (!duringWorkHours("America/Los_Angeles")) return;
    const connections = await prisma.integrationConnection.findMany({
      where: {
        provider: "krisp",
        enabled: true,
        paused: false,
        processingEnabled: true,
        mode: { not: "off" },
        apiKeyCiphertext: { not: null },
      },
    });
    const from = new Date(Date.now() - 3 * 24 * 60 * 60 * 1000).toISOString();
    for (const connection of connections) {
      try {
        const apiKey = await usableSecret(connection);
        const prefs = await prisma.userPreferences.findUnique({ where: { userId: connection.userId } });
        await scanHistory(
          connection.provider,
          connection.id,
          apiKey,
          from,
          prefs?.timezone ?? "America/Los_Angeles",
          1
        );
      } catch (error) {
        const message = error instanceof Error ? error.message : "unknown";
        console.error("krisp poll failed", connection.id.slice(0, 8), message.slice(0, 160));
      }
    }
  } finally {
    polling = false;
  }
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

  const prefsForDay = await prisma.userPreferences.findUnique({ where: { userId: connection.userId } });
  const zone = prefsForDay?.timezone ?? "America/Los_Angeles";
  // Webhook meetings arrive without a start time. Those are checked once Krisp's metadata is read.
  if (job.source.startedAt && !onOrAfterDay(job.source.startedAt, zone)) {
    await excludeBeforeDec1(job.id, job.sourceId);
    return;
  }

  if (!connection.apiKeyCiphertext || !connection.apiKeyIv || !connection.apiKeyTag) {
    await finishJob(job.id, "failed", { errorCategory: "credential", errorMessage: "Missing API key" });
    return;
  }

  let apiKey: string;
  try {
    apiKey = await usableSecret(connection);
  } catch {
    await finishJob(job.id, "failed", { errorCategory: "credential", errorMessage: "Cannot decrypt API key" });
    return;
  }
  const sourceAdapter = adapterFor(connection.provider);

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
    const meta = await sourceAdapter.fetchMetadata(apiKey, job.source.providerObjectId);
    if (meta.stillProcessing) {
      await prisma.sourceRecord.update({
        where: { id: job.sourceId },
        data: { processingState: "waiting_for_content" },
      });
      await scheduleRetry(job.id, "waiting_for_content", "Meeting still processing", backoffMs(job.attempts, "waiting_for_content"), "waiting_for_content");
      return;
    }

    if (!job.source.startedAt) {
      const started = meta.startedAt ? new Date(meta.startedAt) : null;
      if (!started || Number.isNaN(started.getTime()) || !onOrAfterDay(started, zone)) {
        await excludeBeforeDec1(job.id, job.sourceId);
        return;
      }
      await prisma.sourceRecord.update({ where: { id: job.sourceId }, data: { startedAt: started } });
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

    const content = await sourceAdapter.fetchContent(apiKey, job.source.providerObjectId);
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
    const identityNames = await identityNamesFor(connection.userId);

    const extracted = await extractCandidates({
      transcriptText: content.transcriptText,
      notesText: content.notesText,
      identityNames,
      meetingStartedAt: content.startedAt,
      timezone: prefs?.timezone ?? "UTC",
    });

    if (!extracted.ok) {
      const message = extracted.error;
      const credential = message.includes("INTEGRATION_MODEL") || message.includes("OPENAI_API_KEY");
      const permanent = credential || permanentReadError(message);
      if (permanent || job.attempts >= 5) {
        const category = credential ? "credential" : permanent ? "read_failed" : "transient";
        await finishJob(job.id, "failed", { errorCategory: category, errorMessage: message });
        if (credential) {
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
        } else {
          await warnReadFailed(connection);
        }
        return;
      }
      await scheduleRetry(job.id, "transient", message, backoffMs(job.attempts, "transient"));
      return;
    }

    const cost = estimateExtractionUsd(extracted.inputTokens, extracted.outputTokens);
    const perMeeting = connection.perMeetingBudgetUsd ?? Number(process.env.INTEGRATION_PER_MEETING_BUDGET_USD ?? "1");
    if (cost > perMeeting) {
      await finishJob(job.id, "failed", { errorCategory: "budget_paused", errorMessage: "Per-meeting budget exceeded", estimatedUsd: cost });
      return;
    }

    // Task notes name the meeting they came from, so record its title before publishing.
    const meetingTitle = meta.title ?? content.title ?? null;
    if (meetingTitle) {
      await prisma.sourceRecord.update({ where: { id: job.sourceId }, data: { eligibleTitle: meetingTitle } });
    }

    const sourceText = `${content.notesText}\n${content.transcriptText}`;
    // On a re-scan, maybes that already became tasks stay gone.
    const maybes: string[] = [];
    for (const line of extracted.data.maybes ?? []) {
      if (!(await taskAlreadyTracked(connection.userId, line))) maybes.push(line);
    }
    let createdForNotice = 0;

    for (const raw of extracted.data.candidates) {
      if (raw.evidenceQuote && !quoteInSource(raw.evidenceQuote, sourceText)) {
        continue;
      }
      const draft = {
        title: raw.title,
        nextStep: nextStepWithDetails(raw.nextStep, raw.details),
        contact: raw.contact,
        description: raw.summary ?? null,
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
      if (!isUsersAction(draft, identityNames)) continue;
      if (await taskAlreadyTracked(connection.userId, raw.title)) continue;
      const preview = decidePublication(draft, policy);
      const candidate = await upsertCandidateFromDraft({
        userId: connection.userId,
        sourceId: job.sourceId,
        jobId: job.id,
        draft,
        preview,
        people: meetingPeople(content.speakers, identityNames),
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
        // Non-task mentions stay with the meeting instead of the review queue.
        meetingNotes: extracted.data.notes?.length ? extracted.data.notes : Prisma.DbNull,
        // Possible tasks wait under the meeting's name in Pending until the person adds or dismisses them.
        meetingMaybes: maybes.length ? maybes : Prisma.DbNull,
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
    await prisma.integrationNotice.updateMany({
      where: { userId: connection.userId, dedupeKey: `read:${connection.id}`, seenAt: null },
      data: { seenAt: new Date() },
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
      if (job.attempts >= 8) {
        await finishJob(job.id, "failed", { errorCategory: "rate_limit", errorMessage: error.message });
        await warnReadFailed(connection);
        return;
      }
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
    if (job.attempts >= 5) {
      await finishJob(job.id, "failed", { errorCategory: "transient", errorMessage: message });
      await warnReadFailed(connection);
      return;
    }
    await scheduleRetry(job.id, "transient", message, backoffMs(job.attempts, "transient"));
  }
}

export function meetingPeople(speakers: Record<string, string>, identityNames: string[] = []): string[] {
  const seen = new Set<string>();
  const names: string[] = [];
  for (const raw of Object.values(speakers)) {
    const name = raw.replace(/\{\{|\}\}/g, "").trim();
    if (!name || /^speaker\s*\d+$/i.test(name)) continue;
    if (isMe(name, identityNames)) continue;
    const key = name.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    names.push(name);
  }
  return names.slice(0, 12);
}

function permanentReadError(message: string): boolean {
  return /responses 400|invalid schema|invalid_model_output/i.test(message);
}

async function warnReadFailed(connection: { id: string; userId: string }) {
  await prisma.integrationConnection.update({
    where: { id: connection.id },
    data: { health: "read_failed" },
  });
  await createNotice({
    userId: connection.userId,
    connectionId: connection.id,
    kind: "read_failed",
    title: "Krisp meetings could not be read",
    body: "Taskr stopped retrying so it would not keep failing in the background.",
    dedupeKey: `read:${connection.id}`,
  });
}

async function excludeBeforeDec1(jobId: string, sourceId: string) {
  await excludeSource(sourceId, "before_dec_1");
  await finishJob(jobId, "excluded", { errorCategory: "excluded", errorMessage: "Meeting is before December 1" });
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
