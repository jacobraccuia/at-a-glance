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
      description: draft.description ?? null,
      outcome: "keep_restricted",
      reason: "Not a confirmed personal action",
    };
  }

  if (draft.containsRestrictedHint) {
    return {
      title: draft.title,
      nextStep: draft.nextStep ?? null,
      contact: draft.contact ?? null,
      description: draft.description ?? null,
      outcome: "review",
      reason: "Candidate may include restricted context",
    };
  }

  if (!draft.ownershipConfidence || !["explicit", "assigned_request"].includes(draft.ownershipConfidence)) {
    return {
      title: draft.title,
      nextStep: draft.nextStep ?? null,
      contact: draft.contact ?? null,
      description: draft.description ?? null,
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
      description: draft.description ?? null,
      outcome: "review",
      reason: "Useful title cannot be published without restricted detail",
    };
  }

  if (policy.publicationMode === "review" || !policy.automaticPublish) {
    return {
      title: publishedTitle,
      nextStep: draft.nextStep ?? null,
      contact: draft.contact ?? null,
      description: draft.description ?? null,
      outcome: "review",
      reason: "Connection requires review before publication",
    };
  }

  return {
    title: publishedTitle,
    nextStep: draft.nextStep ?? null,
    contact: draft.contact ?? null,
    description: draft.description ?? null,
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

export function cleanPersonName(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const trimmed = raw.replace(/\{\{|\}\}/g, " ").replace(/\s+/g, " ").trim();
  if (!trimmed) return null;
  if (/^speaker\s*\d+$/i.test(trimmed)) return null;
  return trimmed;
}

function nameTokens(value: string): string[] {
  return value.toLowerCase().split(" ").filter((part) => part.length >= 3);
}

export function personMatches(name: string, identity: string): boolean {
  const left = nameTokens(name);
  const right = nameTokens(identity);
  if (left.length === 0 || right.length === 0) return false;
  const short = left.length <= right.length ? left : right;
  const long = left.length <= right.length ? right : left;
  return short.every((part) => long.includes(part));
}

function addressedTo(title: string, names: string[]): boolean {
  const text = title.toLowerCase();
  for (const name of names) {
    const first = nameTokens(name)[0];
    if (!first) continue;
    const pattern = new RegExp(
      `\\b(discuss|talk|meet|email|call|ask|tell|message|ping|text|schedule|follow up)( with| to)?\\s+${first}\\b`,
      "i"
    );
    if (pattern.test(text)) return true;
  }
  return false;
}

const UNNAMED_OWNER = /^(me|i|myself|you|user|the user|owner|unknown|n\/a|none)$/i;

/**
 * False when the item is clearly someone else's: not in my actions, aimed at you,
 * or owned by a named person who is not you. An item in my actions with no owner
 * named stays, because the model was already told to return only your actions.
 */
export function isUsersAction(
  input: {
    title: string;
    ownerName?: string | null;
    personalOwner?: string | null;
    group?: string | null;
  },
  identityNames: string[]
): boolean {
  if (/\{\{/.test(input.title)) return false;
  if (input.group && input.group !== "my_actions") return false;
  const names = identityNames.map(cleanPersonName).filter((name): name is string => Boolean(name));
  if (names.length > 0 && addressedTo(input.title, names)) return false;
  const owners = [cleanPersonName(input.personalOwner), cleanPersonName(input.ownerName)].filter(
    (owner): owner is string => Boolean(owner) && !UNNAMED_OWNER.test(owner!)
  );
  if (owners.length === 0 || names.length === 0) return true;
  return owners.some((owner) => names.some((name) => personMatches(owner, name)));
}

/** True when this name is one of yours. */
export function isMe(name: string | null | undefined, identityNames: string[]): boolean {
  const cleaned = cleanPersonName(name);
  if (!cleaned) return false;
  return identityNames.some((identity) => {
    const mine = cleanPersonName(identity);
    return Boolean(mine && personMatches(cleaned, mine));
  });
}

/** Evidence as shown to you: you are not listed among the people in your own meeting. */
export function evidenceForViewer(evidence: unknown, identityNames: string[]): unknown {
  if (!evidence || typeof evidence !== "object" || Array.isArray(evidence)) return evidence;
  const copy = { ...(evidence as Record<string, unknown>) };
  if (Array.isArray(copy.people)) {
    copy.people = copy.people.filter((name) => typeof name === "string" && !isMe(name, identityNames));
  }
  if (typeof copy.speaker === "string" && isMe(copy.speaker, identityNames)) copy.speaker = null;
  return copy;
}
