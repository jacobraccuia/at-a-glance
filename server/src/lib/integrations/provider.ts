export type ProviderCapability =
  | "webhooks"
  | "list"
  | "transcript"
  | "notes"
  | "tags"
  | "shared_meetings";

export interface NormalizedEvent {
  providerEventId: string;
  eventType: string;
  providerObjectId: string;
  correlationId?: string;
}

export interface DiscoveryPage {
  items: Array<{
    providerObjectId: string;
    title?: string | null;
    startedAt?: string | null;
    ownership?: string | null;
    status?: string | null;
  }>;
  nextCursor: string | null;
  total?: number;
}

export interface SourceContent {
  providerObjectId: string;
  title?: string | null;
  startedAt?: string | null;
  ownership?: string | null;
  sourceLink?: string | null;
  contentHash: string;
  transcriptText: string;
  notesText: string;
  speakers: Record<string, string>;
  segments: Array<{ speaker: number; text: string; start: number; end: number }>;
  ready: boolean;
  stillProcessing: boolean;
}

export interface ProviderAdapter {
  readonly provider: string;
  capabilities(): ProviderCapability[];
  validateConnection(apiKey: string): Promise<{ ok: true; identity: string } | { ok: false; error: string }>;
  normalizeEvent(body: unknown): NormalizedEvent | null;
  discoverPage(apiKey: string, opts: { cursor?: string; from?: string; limit?: number }): Promise<DiscoveryPage>;
  fetchMetadata(apiKey: string, providerObjectId: string): Promise<{
    title?: string | null;
    startedAt?: string | null;
    ownership?: string | null;
    status?: string | null;
    sourceLink?: string | null;
    stillProcessing: boolean;
  }>;
  fetchContent(apiKey: string, providerObjectId: string): Promise<SourceContent>;
  sourceLink(providerObjectId: string, metadata?: { sourceLink?: string | null }): string | null;
}
