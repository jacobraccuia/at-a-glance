import { describe, it, expect, afterAll } from "vitest";
import request from "supertest";
import { createApp } from "../src/index.js";
import { prisma } from "../src/db/client.js";

const app = createApp();
const email = `int-complete-${Date.now()}@example.com`;

afterAll(async () => {
  await prisma.user.deleteMany({ where: { email } });
  await prisma.$disconnect();
});

describe("meeting follow-up marked completed", () => {
  it("creates the task already done instead of dismissing it", async () => {
    process.env.INTEGRATION_CREDENTIAL_KEY =
      process.env.INTEGRATION_CREDENTIAL_KEY || "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    const agent = request.agent(app);
    const reg = await agent
      .post("/api/auth/register")
      .send({ email, password: "password123", displayName: "Done Tester", timezone: "UTC" });
    expect(reg.status).toBe(201);

    const created = await agent.post("/api/integrations/krisp").send({});
    expect(created.status).toBe(201);
    const source = await prisma.sourceRecord.create({
      data: {
        connectionId: created.body.id,
        providerObjectId: "mtg_complete_1",
        processingState: "processed",
        eligibleTitle: "Label sync",
      },
    });
    const candidate = await prisma.candidate.create({
      data: {
        userId: reg.body.id,
        sourceId: source.id,
        title: "Send the split sheet",
        group: "my_actions",
        publishedTitle: "Send the split sheet",
        publicationOutcome: "review",
        reviewState: "pending",
      },
    });

    const res = await agent.post(`/api/integrations/candidates/${candidate.id}/decide`).send({ action: "complete" });
    expect(res.status).toBe(200);
    expect(res.body.taskId).toBeTruthy();

    const task = await prisma.task.findUnique({ where: { id: res.body.taskId } });
    expect(task?.status).toBe("completed");
    expect(task?.completedAt).toBeTruthy();
    expect(task?.title).toBe("Send the split sheet");

    const after = await prisma.candidate.findUnique({ where: { id: candidate.id } });
    expect(after?.reviewState).toBe("published");

    const pending = await agent.get("/api/integrations/candidates?pending=1");
    expect(pending.body.some((row: { id: string }) => row.id === candidate.id)).toBe(false);
  });
});
