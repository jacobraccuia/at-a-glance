import { Router } from "express";
import express from "express";
import { prisma } from "../../db/client.js";
import { hashSecret } from "../../lib/integrations/crypto.js";
import { krispAdapter } from "../../lib/integrations/krisp/adapter.js";
import { enqueueSourceJob } from "../../lib/integrations/queue.js";

export const krispWebhookRouter = Router();

// Smaller dedicated parser so oversized transcript bodies are rejected here.
krispWebhookRouter.use(express.json({ limit: "256kb" }));

krispWebhookRouter.post("/:connectionId", async (req, res) => {
  const isProduction = process.env.NODE_ENV === "production";
  if (isProduction && !req.secure) {
    return res.status(400).json({ error: "HTTPS required" });
  }

  const connection = await prisma.integrationConnection.findFirst({
    where: { id: req.params.connectionId, provider: "krisp", enabled: true },
  });
  if (!connection || !connection.webhookSecretHash) {
    return res.status(401).json({ error: "Not authenticated" });
  }

  const header = req.header("authorization") ?? "";
  const match = /^Bearer\s+(\S+)$/i.exec(header);
  if (!match || hashSecret(match[1]) !== connection.webhookSecretHash) {
    return res.status(401).json({ error: "Not authenticated" });
  }

  if (!req.is("application/json")) {
    return res.status(400).json({ error: "Content-Type must be application/json" });
  }

  const normalized = krispAdapter.normalizeEvent(req.body);
  if (!normalized) {
    // Do not persist the body.
    return res.status(400).json({ error: "Unsupported payload" });
  }

  try {
    const existingEvent = await prisma.incomingEvent.findUnique({
      where: {
        connectionId_providerEventId: {
          connectionId: connection.id,
          providerEventId: normalized.providerEventId,
        },
      },
    });
    if (existingEvent) {
      return res.status(200).json({ ok: true, duplicate: true });
    }

    const source = await prisma.sourceRecord.upsert({
      where: {
        connectionId_providerObjectId: {
          connectionId: connection.id,
          providerObjectId: normalized.providerObjectId,
        },
      },
      create: {
        connectionId: connection.id,
        providerObjectId: normalized.providerObjectId,
        processingState: "received",
      },
      update: {},
    });

    await prisma.incomingEvent.create({
      data: {
        connectionId: connection.id,
        sourceId: source.id,
        providerEventId: normalized.providerEventId,
        eventType: normalized.eventType,
        correlationId: normalized.correlationId,
        outcome: "accepted",
      },
    });

    const job = await enqueueSourceJob({
      connectionId: connection.id,
      sourceId: source.id,
      state: "queued",
    });

    await prisma.integrationConnection.update({
      where: { id: connection.id },
      data: { lastEventAt: new Date(), health: "event_received" },
    });

    return res.status(200).json({ ok: true, jobId: job.id });
  } catch {
    return res.status(500).json({ error: "Persistence failed" });
  }
});
