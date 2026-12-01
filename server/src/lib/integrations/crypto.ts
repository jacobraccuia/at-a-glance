import { createCipheriv, createDecipheriv, createHash, randomBytes } from "node:crypto";

const ALGO = "aes-256-gcm";

function credentialKey(): Buffer {
  const raw = process.env.INTEGRATION_CREDENTIAL_KEY?.trim();
  if (!raw) {
    throw new Error("INTEGRATION_CREDENTIAL_KEY is not set");
  }
  if (/^[0-9a-fA-F]{64}$/.test(raw)) {
    return Buffer.from(raw, "hex");
  }
  return createHash("sha256").update(raw).digest();
}

export function hashSecret(secret: string): string {
  return createHash("sha256").update(secret).digest("hex");
}

export function generateWebhookSecret(): string {
  return `tr_wh_${randomBytes(32).toString("base64url")}`;
}

export function encryptSecret(plain: string): { ciphertext: string; iv: string; tag: string } {
  const iv = randomBytes(12);
  const cipher = createCipheriv(ALGO, credentialKey(), iv);
  const encrypted = Buffer.concat([cipher.update(plain, "utf8"), cipher.final()]);
  return {
    ciphertext: encrypted.toString("base64"),
    iv: iv.toString("base64"),
    tag: cipher.getAuthTag().toString("base64"),
  };
}

export function decryptSecret(parts: { ciphertext: string; iv: string; tag: string }): string {
  const decipher = createDecipheriv(ALGO, credentialKey(), Buffer.from(parts.iv, "base64"));
  decipher.setAuthTag(Buffer.from(parts.tag, "base64"));
  return Buffer.concat([
    decipher.update(Buffer.from(parts.ciphertext, "base64")),
    decipher.final(),
  ]).toString("utf8");
}

export function credentialsConfigured(): boolean {
  return Boolean(process.env.INTEGRATION_CREDENTIAL_KEY?.trim());
}
