import { prisma } from "../../db/client.js";
import type { CandidateDraft } from "./policy.js";

export function normalizeTitle(s: string): string {
  return s.toLowerCase().replace(/[^a-z0-9\s]/g, " ").replace(/\s+/g, " ").trim();
}

export async function taskAlreadyTracked(userId: string, title: string): Promise<boolean> {
  const needle = normalizeTitle(title);
  if (needle.length < 3) return false;
  const tasks = await prisma.task.findMany({
    where: { userId },
    select: { title: true },
  });
  return tasks.some((task) => {
    const have = normalizeTitle(task.title);
    if (!have) return false;
    if (have === needle) return true;
    const shorter = Math.min(have.length, needle.length);
    return shorter >= 12 && (have.includes(needle) || needle.includes(have));
  });
}

function normalize(s: string): string {
  return s.toLowerCase().replace(/[^a-z0-9\s]/g, " ").replace(/\s+/g, " ").trim();
}

export async function findMatchingCandidate(userId: string, draft: CandidateDraft) {
  const open = await prisma.candidate.findMany({
    where: {
      userId,
      status: { in: ["open", "done", "dismissed"] },
    },
    orderBy: { updatedAt: "desc" },
    take: 200,
  });
  const needle = normalize(draft.title);
  const exact = open.filter((c) => normalize(c.title) === needle);
  if (exact.length === 1) return { match: exact[0], ambiguous: false };
  if (exact.length > 1) return { match: null, ambiguous: true };

  const fuzzy = open.filter((c) => {
    const title = normalize(c.title);
    return title.includes(needle) || needle.includes(title);
  });
  if (fuzzy.length === 1 && needle.length >= 12) return { match: fuzzy[0], ambiguous: false };
  if (fuzzy.length > 1) return { match: null, ambiguous: true };
  return { match: null, ambiguous: false };
}

export async function upsertCandidateFromDraft(input: {
  userId: string;
  sourceId: string;
  jobId: string;
  draft: CandidateDraft & {
    ownerName?: string | null;
    personalOwner?: string | null;
    ownershipConfidence?: string | null;
    ownershipNote?: string | null;
    priority?: string | null;
    priorityBasis?: string | null;
    dueText?: string | null;
    deadlineType?: string | null;
    evidenceQuote?: string | null;
    speakerLabel?: string | null;
  };
  people?: string[];
  preview: {
    title: string;
    nextStep: string | null;
    contact: string | null;
    description: string | null;
    outcome: "publish" | "review" | "keep_restricted" | "discard";
    reason: string;
  };
}) {
  const { match, ambiguous } = await findMatchingCandidate(input.userId, input.draft);
  if (ambiguous) {
    return prisma.candidate.create({
      data: {
        userId: input.userId,
        sourceId: input.sourceId,
        jobId: input.jobId,
        group: "needs_review",
        status: "open",
        title: input.draft.title,
        nextStep: input.draft.nextStep ?? null,
        ownerName: input.draft.ownerName ?? null,
        personalOwner: input.draft.personalOwner ?? null,
        ownershipConfidence: input.draft.ownershipConfidence ?? null,
        ownershipNote: "Ambiguous match to existing candidates",
        publishedTitle: input.preview.title,
        publishedNextStep: input.preview.nextStep,
        publishedContact: input.preview.contact,
        publishedDescription: input.preview.description,
        publicationOutcome: "review",
        reviewState: "pending",
        evidence: {
          quote: input.draft.evidenceQuote ?? null,
          speaker: input.draft.speakerLabel ?? null,
          reason: input.preview.reason,
          people: input.people ?? [],
        },
      },
    });
  }

  if (match) {
    if (match.status === "done" || match.status === "dismissed" || match.reviewState === "kept_restricted") {
      // Do not reopen. Optionally add evidence only.
      const evidence = Array.isArray((match.evidence as { sources?: unknown })?.sources)
        ? [...((match.evidence as { sources: unknown[] }).sources)]
        : [];
      evidence.push({
        sourceId: input.sourceId,
        quote: input.draft.evidenceQuote ?? null,
        at: new Date().toISOString(),
      });
      return prisma.candidate.update({
        where: { id: match.id },
        data: {
          evidence: {
            ...(typeof match.evidence === "object" && match.evidence && !Array.isArray(match.evidence)
              ? (match.evidence as object)
              : {}),
            sources: evidence,
          } as object,
          version: { increment: 1 },
        },
      });
    }

    const provenance = (match.fieldProvenance as Record<string, string> | null) ?? {};
    return prisma.candidate.update({
      where: { id: match.id },
      data: {
        title: provenance.title === "user" ? undefined : input.draft.title,
        nextStep: provenance.nextStep === "user" ? undefined : input.draft.nextStep ?? null,
        group: provenance.group === "user" ? undefined : input.draft.group,
        publishedTitle: input.preview.title,
        publishedNextStep: input.preview.nextStep,
        publishedContact: input.preview.contact,
        publishedDescription: input.preview.description,
        publicationOutcome: input.preview.outcome,
        reviewState: input.preview.outcome === "publish" ? "approved" : "pending",
        evidence: {
          quote: input.draft.evidenceQuote ?? null,
          speaker: input.draft.speakerLabel ?? null,
          reason: input.preview.reason,
          people: input.people ?? [],
        },
        jobId: input.jobId,
        version: { increment: 1 },
      },
    });
  }

  return prisma.candidate.create({
    data: {
      userId: input.userId,
      sourceId: input.sourceId,
      jobId: input.jobId,
      group: input.draft.group,
      status: "open",
      title: input.draft.title,
      nextStep: input.draft.nextStep ?? null,
      ownerName: input.draft.ownerName ?? null,
      personalOwner: input.draft.personalOwner ?? null,
      ownershipConfidence: input.draft.ownershipConfidence ?? null,
      ownershipNote: input.draft.ownershipNote ?? null,
      priority: input.draft.priority ?? null,
      priorityBasis: input.draft.priorityBasis ?? null,
      dueText: input.draft.dueText ?? null,
      deadlineType: input.draft.deadlineType ?? null,
      publishedTitle: input.preview.title,
      publishedNextStep: input.preview.nextStep,
      publishedContact: input.preview.contact,
      publishedDescription: input.preview.description,
      publicationOutcome: input.preview.outcome,
      reviewState: input.preview.outcome === "publish" ? "approved" : "pending",
      evidence: {
        quote: input.draft.evidenceQuote ?? null,
        speaker: input.draft.speakerLabel ?? null,
        reason: input.preview.reason,
        people: input.people ?? [],
      },
    },
  });
}
