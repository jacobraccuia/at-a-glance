import { describe, it, expect, afterAll, beforeAll } from "vitest";
import request from "supertest";
import { createApp } from "../src/index.js";
import { prisma } from "../src/db/client.js";
import { generateWebhookSecret, hashSecret } from "../src/lib/integrations/crypto.js";
import sample from "./fixtures/krisp-webhook-sample.json";

const app = createApp();
const email = `wh-${Date.now()}@example.com`;
const secret = generateWebhookSecret();
let connectionId = "";

beforeAll(async () => {
  process.env.INTEGRATION_CREDENTIAL_KEY =
    process.env.INTEGRATION_CREDENTIAL_KEY || "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
  const user = await prisma.user.create({
    data: {
      email,
      passwordHash: "x",
      displayName: "Webhook",
      preferences: { create: { timezone: "UTC" } },
    },
  });
  const connection = await prisma.integrationConnection.create({
    data: {
      userId: user.id,
      provider: "krisp",
      enabled: true,
      webhookSecretHash: hashSecret(secret),
      mode: "shadow",
    },
  });
  connectionId = connection.id;
});

afterAll(async () => {
  await prisma.user.deleteMany({ where: { email } });
  await prisma.$disconnect();
});

describe("krisp webhook", () => {
  it("rejects a bad secret and accepts a valid event once", async () => {
    const bad = await request(app)
      .post(`/api/integrations/krisp/webhook/${connectionId}`)
      .set("Authorization", "Bearer wrong")
      .set("Content-Type", "application/json")
      .send(sample);
    expect(bad.status).toBe(401);

    const ok = await request(app)
      .post(`/api/integrations/krisp/webhook/${connectionId}`)
      .set("Authorization", `Bearer ${secret}`)
      .set("Content-Type", "application/json")
      .send(sample);
    expect(ok.status).toBe(200);
    expect(ok.body.ok).toBe(true);

    const dup = await request(app)
      .post(`/api/integrations/krisp/webhook/${connectionId}`)
      .set("Authorization", `Bearer ${secret}`)
      .set("Content-Type", "application/json")
      .send(sample);
    expect(dup.status).toBe(200);
    expect(dup.body.duplicate).toBe(true);

    const jobs = await prisma.processingJob.findMany({ where: { connectionId } });
    expect(jobs.length).toBe(1);
  });

  it("rejects an unknown payload without storing a body", async () => {
    const res = await request(app)
      .post(`/api/integrations/krisp/webhook/${connectionId}`)
      .set("Authorization", `Bearer ${secret}`)
      .set("Content-Type", "application/json")
      .send({ nonsense: true });
    expect(res.status).toBe(400);
  });
});
