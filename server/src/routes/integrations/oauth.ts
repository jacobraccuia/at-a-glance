import { Router } from "express";
import type { Request } from "express";
import { prisma } from "../../db/client.js";
import { requireAuth } from "../../middleware/requireAuth.js";
import { credentialsConfigured, encryptSecret } from "../../lib/integrations/crypto.js";
import { signOAuthState, readOAuthState } from "../../lib/integrations/oauthState.js";
import { packToken } from "../../lib/integrations/mail/token.js";
import { gmailAdapter } from "../../lib/integrations/mail/gmail.js";
import { slackAdapter } from "../../lib/integrations/mail/slack.js";

export const oauthRouter = Router();

function base(req: Request): string {
  const proto = (req.get("x-forwarded-proto") ?? req.protocol).split(",")[0].trim();
  const host = (req.get("x-forwarded-host") ?? req.get("host") ?? "").split(",")[0].trim();
  return `${proto}://${host}`;
}

function callback(req: Request, provider: string): string {
  return `${base(req)}/api/integrations/oauth/${provider}/callback`;
}

function appReturn(provider: string, ok: boolean, error?: string): string {
  const params = new URLSearchParams({ provider, ok: ok ? "1" : "0" });
  if (error) params.set("error", error);
  return `taskr://oauth?${params.toString()}`;
}

oauthRouter.get("/:provider/start", requireAuth, (req, res) => {
  const provider = req.params.provider;
  if (provider !== "gmail" && provider !== "slack") return res.status(404).json({ error: "Unknown integration" });
  if (!credentialsConfigured()) {
    return res.status(503).json({ error: "INTEGRATION_CREDENTIAL_KEY is not configured" });
  }
  const redirect = callback(req, provider);
  const state = signOAuthState(req.session.userId!, provider);
  if (provider === "gmail") {
    const clientId = process.env.GOOGLE_CLIENT_ID?.trim();
    if (!clientId || !process.env.GOOGLE_CLIENT_SECRET?.trim()) {
      return res.status(503).json({ error: "Gmail sign-in is not configured yet." });
    }
    const url = new URL("https://accounts.google.com/o/oauth2/v2/auth");
    url.searchParams.set("client_id", clientId);
    url.searchParams.set("redirect_uri", redirect);
    url.searchParams.set("response_type", "code");
    url.searchParams.set("scope", "https://www.googleapis.com/auth/gmail.readonly");
    url.searchParams.set("access_type", "offline");
    url.searchParams.set("prompt", "consent");
    url.searchParams.set("state", state);
    return res.json({ url: url.toString() });
  }
  const clientId = process.env.SLACK_CLIENT_ID?.trim();
  if (!clientId || !process.env.SLACK_CLIENT_SECRET?.trim()) {
    return res.status(503).json({ error: "Slack sign-in is not configured yet." });
  }
  const url = new URL("https://slack.com/oauth/v2/authorize");
  url.searchParams.set("client_id", clientId);
  url.searchParams.set("redirect_uri", redirect);
  url.searchParams.set("user_scope", "channels:history,groups:history,im:history,mpim:history,channels:read,groups:read,im:read,mpim:read,users:read");
  url.searchParams.set("state", state);
  return res.json({ url: url.toString() });
});

oauthRouter.get("/:provider/callback", async (req, res) => {
  const provider = req.params.provider === "google" ? "gmail" : req.params.provider;
  const state = typeof req.query.state === "string" ? readOAuthState(req.query.state) : null;
  const code = typeof req.query.code === "string" ? req.query.code : "";
  if (!state || state.provider !== provider || !code) {
    return res.redirect(appReturn(provider, false, "The sign-in did not finish."));
  }
  try {
    const redirect = callback(req, provider === "gmail" ? "gmail" : "slack");
    const token = provider === "gmail" ? await exchangeGoogle(code, redirect) : await exchangeSlack(code, redirect);
    const check = provider === "gmail"
      ? await gmailAdapter.validateConnection(token.accessToken)
      : await slackAdapter.validateConnection(token.accessToken);
    if (!check.ok) return res.redirect(appReturn(provider, false, check.error));
    await saveConnection(state.userId, provider, token);
    return res.redirect(appReturn(provider, true));
  } catch (error) {
    const message = error instanceof Error ? error.message : "The sign-in did not finish.";
    return res.redirect(appReturn(provider, false, message));
  }
});

async function exchangeGoogle(code: string, redirect: string): Promise<{ accessToken: string; refreshToken?: string; expiresAt?: number }> {
  const body = new URLSearchParams({
    code,
    client_id: process.env.GOOGLE_CLIENT_ID ?? "",
    client_secret: process.env.GOOGLE_CLIENT_SECRET ?? "",
    redirect_uri: redirect,
    grant_type: "authorization_code",
  });
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body,
  });
  const json = (await res.json()) as { access_token?: string; refresh_token?: string; expires_in?: number; error_description?: string };
  if (!res.ok || !json.access_token) throw new Error(json.error_description || "Gmail refused the sign-in.");
  return {
    accessToken: json.access_token,
    refreshToken: json.refresh_token,
    expiresAt: Date.now() + (json.expires_in ?? 3600) * 1000,
  };
}

async function exchangeSlack(code: string, redirect: string): Promise<{ accessToken: string }> {
  const body = new URLSearchParams({
    code,
    client_id: process.env.SLACK_CLIENT_ID ?? "",
    client_secret: process.env.SLACK_CLIENT_SECRET ?? "",
    redirect_uri: redirect,
  });
  const res = await fetch("https://slack.com/api/oauth.v2.access", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body,
  });
  const json = (await res.json()) as {
    ok?: boolean;
    error?: string;
    authed_user?: { access_token?: string };
  };
  const access = json.authed_user?.access_token;
  if (!json.ok || !access) throw new Error(json.error || "Slack refused the sign-in.");
  return { accessToken: access };
}

async function saveConnection(
  userId: string,
  provider: string,
  token: { accessToken: string; refreshToken?: string; expiresAt?: number }
) {
  const sealed = encryptSecret(packToken(token));
  const existing = await prisma.integrationConnection.findFirst({
    where: { userId, provider, enabled: true },
  });
  const data = {
    apiKeyCiphertext: sealed.ciphertext,
    apiKeyIv: sealed.iv,
    apiKeyTag: sealed.tag,
    health: "key_ok",
    enabled: true,
    paused: false,
    mode: "shadow" as const,
    processingEnabled: true,
    legacyWriterRetired: true,
  };
  const connection = existing
    ? await prisma.integrationConnection.update({ where: { id: existing.id }, data })
    : await prisma.integrationConnection.create({ data: { userId, provider, ...data } });
  const policy = await prisma.sourcePolicy.findFirst({ where: { connectionId: connection.id } });
  if (!policy) {
    await prisma.sourcePolicy.create({
      data: {
        connectionId: connection.id,
        publicationMode: "review",
        processingAllowed: true,
        automaticPublish: false,
        exclusionRules: { titleContains: [] },
      },
    });
  }
}
