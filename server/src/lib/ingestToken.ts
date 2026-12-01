import { createHash, randomBytes } from "node:crypto";

export function generateIngestToken(): string {
  return `tr_ingest_${randomBytes(32).toString("base64url")}`;
}

export function hashIngestToken(token: string): string {
  return createHash("sha256").update(token).digest("hex");
}
