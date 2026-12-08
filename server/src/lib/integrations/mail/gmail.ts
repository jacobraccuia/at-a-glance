import { createHash } from "node:crypto";
import type { DiscoveryPage, ProviderAdapter, SourceContent } from "../provider.js";

const GMAIL = "https://gmail.googleapis.com/gmail/v1/users/me";

async function gmailGet(token: string, path: string): Promise<unknown> {
  const res = await fetch(`${GMAIL}${path}`, { headers: { Authorization: `Bearer ${token}` } });
  const json = (await res.json()) as { error?: { message?: string } };
  if (!res.ok) throw new Error(json.error?.message || "Gmail did not answer.");
  return json;
}

function header(headers: Array<{ name?: string; value?: string }> | undefined, name: string): string {
  return headers?.find((h) => h.name?.toLowerCase() === name.toLowerCase())?.value ?? "";
}

function decode(data: string): string {
  const pad = data.replace(/-/g, "+").replace(/_/g, "/");
  return Buffer.from(pad, "base64").toString("utf8");
}

function plainText(part: { mimeType?: string; body?: { data?: string }; parts?: unknown[] } | undefined): string {
  if (!part) return "";
  if (part.mimeType === "text/plain" && part.body?.data) return decode(part.body.data);
  const parts = Array.isArray(part.parts) ? part.parts : [];
  for (const child of parts) {
    const text = plainText(child as { mimeType?: string; body?: { data?: string }; parts?: unknown[] });
    if (text) return text;
  }
  if (part.body?.data) return decode(part.body.data);
  return "";
}

export const gmailAdapter: ProviderAdapter = {
  provider: "gmail",
  capabilities: () => ["list", "notes"],
  async validateConnection(apiKey) {
    try {
      const profile = (await gmailGet(apiKey, "/profile")) as { emailAddress?: string };
      if (!profile.emailAddress) return { ok: false, error: "Gmail did not share an address." };
      return { ok: true, identity: profile.emailAddress };
    } catch (error) {
      return { ok: false, error: error instanceof Error ? error.message : "Gmail refused the sign-in." };
    }
  },
  normalizeEvent: () => null,
  async discoverPage(apiKey): Promise<DiscoveryPage> {
    const listed = (await gmailGet(
      apiKey,
      "/messages?maxResults=12&q=" + encodeURIComponent("newer_than:14d in:inbox -category:promotions -category:social")
    )) as { messages?: Array<{ id?: string }> };
    const items = [];
    for (const row of listed.messages ?? []) {
      if (!row.id) continue;
      const message = (await gmailGet(apiKey, `/messages/${row.id}?format=metadata&metadataHeaders=Subject&metadataHeaders=From&metadataHeaders=Date`)) as {
        id?: string;
        payload?: { headers?: Array<{ name?: string; value?: string }> };
        internalDate?: string;
      };
      const started = message.internalDate ? new Date(Number(message.internalDate)).toISOString() : null;
      items.push({
        providerObjectId: message.id ?? row.id,
        title: header(message.payload?.headers, "Subject") || "(no subject)",
        startedAt: started,
        ownership: "owned",
        status: "ready",
      });
    }
    return { items, nextCursor: null };
  },
  async fetchMetadata(apiKey, providerObjectId) {
    const message = (await gmailGet(apiKey, `/messages/${providerObjectId}?format=metadata&metadataHeaders=Subject&metadataHeaders=Date`)) as {
      payload?: { headers?: Array<{ name?: string; value?: string }> };
      internalDate?: string;
    };
    return {
      title: header(message.payload?.headers, "Subject") || "(no subject)",
      startedAt: message.internalDate ? new Date(Number(message.internalDate)).toISOString() : null,
      ownership: "owned",
      status: "ready",
      sourceLink: `https://mail.google.com/mail/u/0/#inbox/${providerObjectId}`,
      stillProcessing: false,
    };
  },
  async fetchContent(apiKey, providerObjectId): Promise<SourceContent> {
    const message = (await gmailGet(apiKey, `/messages/${providerObjectId}?format=full`)) as {
      payload?: { headers?: Array<{ name?: string; value?: string }>; mimeType?: string; body?: { data?: string }; parts?: unknown[] };
      internalDate?: string;
      snippet?: string;
    };
    const headers = message.payload?.headers;
    const subject = header(headers, "Subject") || "(no subject)";
    const from = header(headers, "From");
    const body = plainText(message.payload).trim() || message.snippet || "";
    const text = `From: ${from}\nSubject: ${subject}\n\n${body}`;
    return {
      providerObjectId,
      title: subject,
      startedAt: message.internalDate ? new Date(Number(message.internalDate)).toISOString() : null,
      ownership: "owned",
      sourceLink: `https://mail.google.com/mail/u/0/#inbox/${providerObjectId}`,
      contentHash: createHash("sha256").update(text).digest("hex"),
      transcriptText: text.slice(0, 80_000),
      notesText: "",
      speakers: {},
      segments: [],
      ready: true,
      stillProcessing: false,
    };
  },
  sourceLink(providerObjectId) {
    return `https://mail.google.com/mail/u/0/#inbox/${providerObjectId}`;
  },
};
