import type { DiscoveryPage, NormalizedEvent, ProviderAdapter, SourceContent } from "../provider.js";
import {
  flattenNotes,
  flattenTranscript,
  getMeeting,
  hashMeetingContent,
  listMeetings,
  validateKrispKey,
} from "./client.js";
import { parseKrispWebhook } from "./webhook.js";

export const krispAdapter: ProviderAdapter = {
  provider: "krisp",

  capabilities() {
    return ["webhooks", "list", "transcript", "notes", "tags", "shared_meetings"];
  },

  validateConnection(apiKey) {
    return validateKrispKey(apiKey);
  },

  normalizeEvent(body: unknown): NormalizedEvent | null {
    return parseKrispWebhook(body);
  },

  async discoverPage(apiKey, opts): Promise<DiscoveryPage> {
    const page = await listMeetings(apiKey, opts);
    return {
      nextCursor: page.next_cursor,
      total: page.total,
      items: (page.meetings ?? []).map((m) => ({
        providerObjectId: String(m.id ?? ""),
        title: typeof m.title === "string" ? m.title : null,
        startedAt: typeof m.started_at === "string" ? m.started_at : null,
        ownership: typeof m.ownership === "string" ? m.ownership : null,
        status: typeof m.status === "string" ? m.status : null,
      })).filter((m) => m.providerObjectId),
    };
  },

  async fetchMetadata(apiKey, providerObjectId) {
    const { status, body } = await getMeeting(apiKey, providerObjectId, "title,started_at,status,ownership");
    if (status === 409) {
      return { stillProcessing: true, title: null, startedAt: null, ownership: null, status: "processing", sourceLink: null };
    }
    if (status === 404) {
      return { stillProcessing: false, title: null, startedAt: null, ownership: null, status: "missing", sourceLink: null };
    }
    if (status !== 200) {
      throw new Error(`krisp meeting ${status}`);
    }
    return {
      stillProcessing: false,
      title: typeof body.title === "string" ? body.title : null,
      startedAt: typeof body.started_at === "string" ? body.started_at : null,
      ownership: typeof body.ownership === "string" ? body.ownership : null,
      status: typeof body.status === "string" ? body.status : null,
      sourceLink: null,
    };
  },

  async fetchContent(apiKey, providerObjectId): Promise<SourceContent> {
    const { status, body } = await getMeeting(
      apiKey,
      providerObjectId,
      "title,started_at,status,ownership,transcript,notes"
    );
    if (status === 409) {
      return {
        providerObjectId,
        contentHash: "",
        transcriptText: "",
        notesText: "",
        speakers: {},
        segments: [],
        ready: false,
        stillProcessing: true,
      };
    }
    if (status !== 200) {
      throw new Error(`krisp content ${status}`);
    }
    const flat = flattenTranscript(body.transcript);
    const notesText = flattenNotes((body.notes as { blocks?: unknown })?.blocks);
    const contentHash = hashMeetingContent(flat.text, notesText);
    return {
      providerObjectId,
      title: typeof body.title === "string" ? body.title : null,
      startedAt: typeof body.started_at === "string" ? body.started_at : null,
      ownership: typeof body.ownership === "string" ? body.ownership : null,
      sourceLink: null,
      contentHash,
      transcriptText: flat.text,
      notesText,
      speakers: flat.speakers,
      segments: flat.segments,
      ready: true,
      stillProcessing: false,
    };
  },

  sourceLink(_providerObjectId, metadata) {
    return metadata?.sourceLink ?? null;
  },
};
