import { createHmac, timingSafeEqual } from "node:crypto";

function secret(): string {
  return process.env.SESSION_SECRET?.trim() || process.env.INTEGRATION_CREDENTIAL_KEY?.trim() || "dev-only-insecure-secret";
}

export function signOAuthState(userId: string, provider: string): string {
  const body = Buffer.from(JSON.stringify({ userId, provider, exp: Date.now() + 15 * 60 * 1000 })).toString("base64url");
  const sig = createHmac("sha256", secret()).update(body).digest("base64url");
  return `${body}.${sig}`;
}

export function readOAuthState(state: string): { userId: string; provider: string } | null {
  const [body, sig] = state.split(".");
  if (!body || !sig) return null;
  const expected = createHmac("sha256", secret()).update(body).digest("base64url");
  const a = Buffer.from(sig);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !timingSafeEqual(a, b)) return null;
  try {
    const parsed = JSON.parse(Buffer.from(body, "base64url").toString("utf8")) as {
      userId?: string;
      provider?: string;
      exp?: number;
    };
    if (!parsed.userId || !parsed.provider || !parsed.exp || parsed.exp < Date.now()) return null;
    return { userId: parsed.userId, provider: parsed.provider };
  } catch {
    return null;
  }
}
