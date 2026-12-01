import type { Request, Response, NextFunction } from "express";
import { prisma } from "../db/client.js";
import { hashIngestToken } from "../lib/ingestToken.js";

export async function requireIngestAuth(req: Request, res: Response, next: NextFunction) {
  const header = req.header("authorization") ?? "";
  const match = /^Bearer\s+(\S+)$/i.exec(header);
  if (!match) {
    return res.status(401).json({ error: "Not authenticated" });
  }

  const tokenHash = hashIngestToken(match[1]);
  const row = await prisma.ingestToken.findUnique({ where: { tokenHash } });
  if (!row || row.revokedAt) {
    return res.status(401).json({ error: "Not authenticated" });
  }

  req.ingestUserId = row.userId;
  req.ingestTokenId = row.id;
  next();
}
