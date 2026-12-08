import { createHash } from "node:crypto";
import type { DiscoveryPage, ProviderAdapter, SourceContent } from "../provider.js";

async function slack(token: string, method: string, params: Record<string, string> = {}): Promise<Record<string, unknown>> {
  const query = new URLSearchParams(params);
  const res = await fetch(`https://slack.com/api/${method}?${query}`, {
    headers: { Authorization: `Bearer ${token}` },
  });
  const json = (await res.json()) as { ok?: boolean; error?: string };
  if (!res.ok || json.ok === false) throw new Error(json.error || "Slack did not answer.");
  return json as Record<string, unknown>;
}

export const slackAdapter: ProviderAdapter = {
  provider: "slack",
  capabilities: () => ["list", "notes"],
  async validateConnection(apiKey) {
    try {
      const auth = await slack(apiKey, "auth.test");
      const name = typeof auth.user === "string" ? auth.user : "";
      const team = typeof auth.team === "string" ? auth.team : "";
      if (!name) return { ok: false, error: "Slack did not share an account." };
      return { ok: true, identity: team ? `${name} · ${team}` : name };
    } catch (error) {
      return { ok: false, error: error instanceof Error ? error.message : "Slack refused the sign-in." };
    }
  },
  normalizeEvent: () => null,
  async discoverPage(apiKey): Promise<DiscoveryPage> {
    const auth = await slack(apiKey, "auth.test");
    const me = typeof auth.user_id === "string" ? auth.user_id : "";
    const oldest = String(Math.floor((Date.now() - 14 * 24 * 60 * 60 * 1000) / 1000));
    const listed = await slack(apiKey, "users.conversations", {
      types: "im,mpim,public_channel,private_channel",
      exclude_archived: "true",
      limit: "8",
    });
    const channels = Array.isArray(listed.channels) ? listed.channels : [];
    const items: DiscoveryPage["items"] = [];
    for (const channel of channels) {
      const id = typeof (channel as { id?: string }).id === "string" ? (channel as { id: string }).id : "";
      if (!id) continue;
      const history = await slack(apiKey, "conversations.history", { channel: id, oldest, limit: "8" });
      const messages = Array.isArray(history.messages) ? history.messages : [];
      for (const message of messages) {
        const row = message as { ts?: string; text?: string; user?: string; subtype?: string; bot_id?: string };
        if (!row.ts || !row.text || row.bot_id || row.subtype) continue;
        if (me && row.user === me) continue;
        items.push({
          providerObjectId: `${id}:${row.ts}`,
          title: row.text.slice(0, 120),
          startedAt: new Date(Number(row.ts) * 1000).toISOString(),
          ownership: "owned",
          status: "ready",
        });
      }
    }
    return { items, nextCursor: null };
  },
  async fetchMetadata(_apiKey, providerObjectId) {
    const ts = providerObjectId.split(":")[1];
    return {
      title: null,
      startedAt: ts ? new Date(Number(ts) * 1000).toISOString() : null,
      ownership: "owned",
      status: "ready",
      sourceLink: null,
      stillProcessing: false,
    };
  },
  async fetchContent(apiKey, providerObjectId): Promise<SourceContent> {
    const [channel, ts] = providerObjectId.split(":");
    const history = await slack(apiKey, "conversations.history", {
      channel,
      latest: ts,
      oldest: ts,
      inclusive: "true",
      limit: "1",
    });
    const message = (Array.isArray(history.messages) ? history.messages[0] : null) as { text?: string; user?: string } | null;
    const text = message?.text ?? "";
    return {
      providerObjectId,
      title: text.slice(0, 120),
      startedAt: ts ? new Date(Number(ts) * 1000).toISOString() : null,
      ownership: "owned",
      sourceLink: null,
      contentHash: createHash("sha256").update(text).digest("hex"),
      transcriptText: text.slice(0, 20_000),
      notesText: message?.user ? `From Slack user ${message.user}` : "",
      speakers: {},
      segments: [],
      ready: Boolean(text),
      stillProcessing: false,
    };
  },
  sourceLink: () => null,
};
