import type { NormalizedEvent } from "../provider.js";

/**
 * Parse a Krisp webhook body using fields proven by a captured sample or
 * the documented high-level shape (event id + meeting id). Unknown shapes
 * return null; callers must not store the raw body.
 */
export function parseKrispWebhook(body: unknown): NormalizedEvent | null {
  if (!body || typeof body !== "object") return null;
  const root = body as Record<string, unknown>;

  const providerEventId = firstString(root, [
    "event_id",
    "eventId",
    "id",
  ]) ?? firstString(nested(root, "event"), ["id", "event_id", "eventId"]);

  const eventType = firstString(root, [
    "event_type",
    "eventType",
    "type",
    "trigger",
  ]) ?? firstString(nested(root, "event"), ["type", "event_type", "name"]);

  const meeting = nested(root, "meeting") ?? nested(root, "data") ?? root;
  const providerObjectId = firstString(meeting, ["id", "meeting_id", "meetingId"]);

  if (!providerEventId || !eventType || !providerObjectId) return null;

  return {
    providerEventId: String(providerEventId),
    eventType: String(eventType),
    providerObjectId: String(providerObjectId),
    correlationId: firstString(root, ["correlation_id", "correlationId"]) ?? undefined,
  };
}

function nested(root: Record<string, unknown>, key: string): Record<string, unknown> | null {
  const value = root[key];
  return value && typeof value === "object" ? (value as Record<string, unknown>) : null;
}

function firstString(obj: Record<string, unknown> | null, keys: string[]): string | null {
  if (!obj) return null;
  for (const key of keys) {
    const value = obj[key];
    if (typeof value === "string" && value.trim()) return value.trim();
  }
  return null;
}
