import { createHash } from "node:crypto";

const BASE = "https://meeting-api.krisp.ai/v1";

export class KrispApiError extends Error {
  constructor(
    message: string,
    public status: number,
    public retryAfterMs?: number
  ) {
    super(message);
  }
}

async function krispFetch(apiKey: string, path: string, init?: RequestInit): Promise<Response> {
  const res = await fetch(`${BASE}${path}`, {
    ...init,
    headers: {
      Authorization: `Bearer ${apiKey}`,
      Accept: "application/json",
      ...(init?.headers ?? {}),
    },
  });
  if (res.status === 429) {
    const retry = res.headers.get("retry-after");
    const retryAfterMs = retry ? Number(retry) * 1000 : undefined;
    throw new KrispApiError("Rate limit exceeded", 429, Number.isFinite(retryAfterMs) ? retryAfterMs : undefined);
  }
  return res;
}

export async function validateKrispKey(apiKey: string): Promise<{ ok: true; identity: string } | { ok: false; error: string }> {
  const res = await krispFetch(apiKey, "/me");
  if (!res.ok) {
    const body = (await res.json().catch(() => ({}))) as { error?: string };
    return { ok: false, error: body.error ?? `krisp ${res.status}` };
  }
  const json = (await res.json()) as { email?: string; id?: string | number; name?: string };
  const identity = json.email ?? json.name ?? (json.id != null ? String(json.id) : "ok");
  return { ok: true, identity };
}

export async function listMeetings(
  apiKey: string,
  opts: { cursor?: string; from?: string; limit?: number } = {}
) {
  const params = new URLSearchParams();
  params.set("limit", String(opts.limit ?? 50));
  params.set("sort_by", "date");
  params.set("order", "newest");
  if (opts.cursor) params.set("cursor", opts.cursor);
  if (opts.from) params.set("from", opts.from);
  const res = await krispFetch(apiKey, `/meetings?${params}`);
  if (!res.ok) {
    const body = (await res.json().catch(() => ({}))) as { error?: string };
    throw new KrispApiError(body.error ?? `list ${res.status}`, res.status);
  }
  return (await res.json()) as {
    meetings: Array<Record<string, unknown>>;
    next_cursor: string | null;
    total?: number;
  };
}

export async function getMeeting(
  apiKey: string,
  id: string,
  fields: string
): Promise<{ status: number; body: Record<string, unknown> }> {
  const params = new URLSearchParams({ fields });
  const res = await krispFetch(apiKey, `/meetings/${encodeURIComponent(id)}?${params}`);
  const body = (await res.json().catch(() => ({}))) as Record<string, unknown>;
  return { status: res.status, body };
}

export function hashMeetingContent(transcriptText: string, notesText: string): string {
  return createHash("sha256").update(transcriptText).update("\n").update(notesText).digest("hex");
}

export function flattenNotes(blocks: unknown): string {
  if (!Array.isArray(blocks)) return "";
  const lines: string[] = [];
  const walk = (items: unknown[]) => {
    for (const item of items) {
      if (!item || typeof item !== "object") continue;
      const block = item as { text?: unknown; children?: unknown };
      if (typeof block.text === "string" && block.text.trim()) lines.push(block.text.trim());
      if (Array.isArray(block.children)) walk(block.children);
    }
  };
  walk(blocks);
  return lines.join("\n");
}

export function flattenTranscript(transcript: unknown): {
  text: string;
  speakers: Record<string, string>;
  segments: Array<{ speaker: number; text: string; start: number; end: number }>;
} {
  if (!transcript || typeof transcript !== "object") {
    return { text: "", speakers: {}, segments: [] };
  }
  const t = transcript as {
    speakers?: Record<string, { first_name?: string | null; last_name?: string | null }>;
    segments?: Array<{ speaker?: number; text?: string; start?: number; end?: number }>;
  };
  const speakers: Record<string, string> = {};
  for (const [key, value] of Object.entries(t.speakers ?? {})) {
    const name = [value.first_name, value.last_name].filter(Boolean).join(" ").trim();
    speakers[key] = name || `Speaker ${key}`;
  }
  const segments = (t.segments ?? [])
    .filter((s) => typeof s.text === "string")
    .map((s) => ({
      speaker: typeof s.speaker === "number" ? s.speaker : 0,
      text: String(s.text),
      start: typeof s.start === "number" ? s.start : 0,
      end: typeof s.end === "number" ? s.end : 0,
    }));
  const text = segments
    .map((s) => {
      const label = speakers[String(s.speaker)] ?? `Speaker ${s.speaker}`;
      return `${label}: ${s.text}`;
    })
    .join("\n");
  return { text, speakers, segments };
}
