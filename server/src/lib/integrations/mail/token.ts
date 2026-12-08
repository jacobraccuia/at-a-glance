import { prisma } from "../../../db/client.js";
import { decryptSecret, encryptSecret } from "../crypto.js";

export interface StoredToken {
  accessToken: string;
  refreshToken?: string;
  expiresAt?: number;
}

export function packToken(token: StoredToken): string {
  return JSON.stringify(token);
}

export function unpackToken(raw: string): StoredToken {
  if (!raw.startsWith("{")) return { accessToken: raw };
  try {
    const parsed = JSON.parse(raw) as StoredToken;
    if (!parsed.accessToken) return { accessToken: raw };
    return parsed;
  } catch {
    return { accessToken: raw };
  }
}

async function refreshGoogle(token: StoredToken): Promise<StoredToken> {
  const clientId = process.env.GOOGLE_CLIENT_ID?.trim();
  const clientSecret = process.env.GOOGLE_CLIENT_SECRET?.trim();
  if (!clientId || !clientSecret || !token.refreshToken) return token;
  const body = new URLSearchParams({
    client_id: clientId,
    client_secret: clientSecret,
    refresh_token: token.refreshToken,
    grant_type: "refresh_token",
  });
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body,
  });
  const json = (await res.json()) as { access_token?: string; expires_in?: number; error?: string };
  if (!res.ok || !json.access_token) {
    throw new Error(json.error || "Gmail refused to refresh the sign-in.");
  }
  return {
    accessToken: json.access_token,
    refreshToken: token.refreshToken,
    expiresAt: Date.now() + (json.expires_in ?? 3600) * 1000,
  };
}

/** Krisp keys pass through. Gmail refreshes when the access token is near expiry. */
export async function usableSecret(connection: {
  id: string;
  provider: string;
  apiKeyCiphertext: string | null;
  apiKeyIv: string | null;
  apiKeyTag: string | null;
}): Promise<string> {
  if (!connection.apiKeyCiphertext || !connection.apiKeyIv || !connection.apiKeyTag) {
    throw new Error("Missing credential");
  }
  const raw = decryptSecret({
    ciphertext: connection.apiKeyCiphertext,
    iv: connection.apiKeyIv,
    tag: connection.apiKeyTag,
  });
  if (connection.provider !== "gmail") return unpackToken(raw).accessToken;
  const token = unpackToken(raw);
  if (!token.expiresAt || token.expiresAt > Date.now() + 60_000) return token.accessToken;
  const next = await refreshGoogle(token);
  const sealed = encryptSecret(packToken(next));
  await prisma.integrationConnection.update({
    where: { id: connection.id },
    data: { apiKeyCiphertext: sealed.ciphertext, apiKeyIv: sealed.iv, apiKeyTag: sealed.tag },
  });
  return next.accessToken;
}
