import type { PublicationMode, SourcePolicy } from "@prisma/client";
import type { ExclusionRule } from "./scope.js";

export interface EffectivePolicy {
  processingAllowed: boolean;
  publicationMode: PublicationMode;
  automaticPublish: boolean;
  exclusionRules: ExclusionRule;
  selection: Record<string, unknown>;
  retentionDays: number | null;
  allowSharedMeetings: boolean;
}

export function parseExclusionRules(raw: unknown): ExclusionRule {
  if (!raw || typeof raw !== "object") return {};
  const titleContains = (raw as { titleContains?: unknown }).titleContains;
  if (!Array.isArray(titleContains)) return {};
  return {
    titleContains: titleContains.filter((x): x is string => typeof x === "string"),
  };
}

export function resolvePolicy(input: {
  connectionProcessingEnabled: boolean;
  allowSharedMeetings: boolean;
  connectionPolicies: SourcePolicy[];
  organizationPolicies: SourcePolicy[];
}): EffectivePolicy {
  const connection = input.connectionPolicies[0];
  const organization = input.organizationPolicies[0];

  const processingAllowed =
    input.connectionProcessingEnabled &&
    (organization ? organization.processingAllowed : connection?.processingAllowed ?? false);

  const publicationMode: PublicationMode =
    organization?.publicationMode ?? connection?.publicationMode ?? "review";

  const automaticPublish = organization
    ? organization.automaticPublish && publicationMode === "automatic"
    : Boolean(connection?.automaticPublish && publicationMode === "automatic");

  const exclusionRules = parseExclusionRules(
    organization?.exclusionRules ?? connection?.exclusionRules ?? {}
  );

  return {
    processingAllowed,
    publicationMode,
    automaticPublish,
    exclusionRules,
    selection: (organization?.selection ?? connection?.selection ?? {}) as Record<string, unknown>,
    retentionDays: organization?.retentionDays ?? connection?.retentionDays ?? null,
    allowSharedMeetings: input.allowSharedMeetings,
  };
}

export interface CandidateDraft {
  title: string;
  nextStep?: string | null;
  contact?: string | null;
  description?: string | null;
  group: "my_actions" | "waiting" | "needs_review" | "completed";
  ownershipConfidence?: string | null;
  evidenceQuotes?: string[];
  containsRestrictedHint?: boolean;
}

export interface PublishPreview {
  title: string;
  nextStep: string | null;
  contact: string | null;
  description: string | null;
  outcome: "publish" | "review" | "keep_restricted" | "discard";
  reason: string;
}

/**
 * Application publication gate. The model does not write Task rows.
 * Useful names stay when the preview is approved. Restricted context is held.
 */
export function decidePublication(
  draft: CandidateDraft,
  policy: EffectivePolicy
): PublishPreview {
  if (draft.group !== "my_actions") {
    return {
      title: draft.title,
      nextStep: draft.nextStep ?? null,
      contact: draft.contact ?? null,
      description: null,
      outcome: "keep_restricted",
      reason: "Not a confirmed personal action",
    };
  }

  if (draft.containsRestrictedHint) {
    return {
      title: draft.title,
      nextStep: draft.nextStep ?? null,
      contact: draft.contact ?? null,
      description: null,
      outcome: "review",
      reason: "Candidate may include restricted context",
    };
  }

  if (!draft.ownershipConfidence || !["explicit", "assigned_request"].includes(draft.ownershipConfidence)) {
    return {
      title: draft.title,
      nextStep: draft.nextStep ?? null,
      contact: draft.contact ?? null,
      description: null,
      outcome: "review",
      reason: "Ownership is not confirmed",
    };
  }

  const publishedTitle = composePublishedTitle(draft);
  if (!publishedTitle) {
    return {
      title: draft.title,
      nextStep: draft.nextStep ?? null,
      contact: draft.contact ?? null,
      description: null,
      outcome: "review",
      reason: "Useful title cannot be published without restricted detail",
    };
  }

  if (policy.publicationMode === "review" || !policy.automaticPublish) {
    return {
      title: publishedTitle,
      nextStep: draft.nextStep ?? null,
      contact: draft.contact ?? null,
      description: null,
      outcome: "review",
      reason: "Connection requires review before publication",
    };
  }

  return {
    title: publishedTitle,
    nextStep: draft.nextStep ?? null,
    contact: draft.contact ?? null,
    description: null,
    outcome: "publish",
    reason: "Automatic publication allowed",
  };
}

function composePublishedTitle(draft: CandidateDraft): string | null {
  const action = (draft.nextStep || draft.title || "").trim();
  if (!action) return null;
  // Hold titles that look like they carry deal or confidential context.
  const restricted = /\b(acquisition|offer|term sheet|valuation|nda|confidential|pricing|margin|royalt)/i;
  if (restricted.test(action) || restricted.test(draft.title)) {
    return null;
  }
  if (draft.contact?.trim() && !action.toLowerCase().includes(draft.contact.trim().toLowerCase())) {
    return `${action.replace(/\.$/, "")} — ${draft.contact.trim()}`;
  }
  return action;
}
