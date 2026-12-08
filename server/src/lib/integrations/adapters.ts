import type { ProviderAdapter } from "./provider.js";
import { krispAdapter } from "./krisp/adapter.js";
import { gmailAdapter } from "./mail/gmail.js";
import { slackAdapter } from "./mail/slack.js";

export function adapterFor(provider: string): ProviderAdapter {
  if (provider === "gmail") return gmailAdapter;
  if (provider === "slack") return slackAdapter;
  return krispAdapter;
}
