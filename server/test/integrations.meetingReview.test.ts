import { describe, it, expect, afterAll } from "vitest";
import request from "supertest";
import { createApp } from "../src/index.js";
import { prisma } from "../src/db/client.js";

const app = createApp();
const stamp = Date.now();
const emailA = `review-a-${stamp}@example.com`;
const emailB = `review-b-${stamp}@example.com`;

afterAll(async () => {
  await prisma.user.deleteMany({ where: { email: { in: [emailA, emailB] } } });
  await prisma.$disconnect();
});

describe("meeting review in Pending", () => {
  it("lists maybes and notes by meeting, adds them as tasks, and clears a meeting", async () => {
    const agentA = request.agent(app);
    const agentB = request.agent(app);
    expect((await agentA.post("/api/auth/register").send({ email: emailA, password: "password123", displayName: "User A", timezone: "UTC" })).status).toBe(201);
    expect((await agentB.post("/api/auth/register").send({ email: emailB, password: "password123", displayName: "User B", timezone: "UTC" })).status).toBe(201);

    process.env.INTEGRATION_CREDENTIAL_KEY =
      process.env.INTEGRATION_CREDENTIAL_KEY || "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    const created = await agentA.post("/api/integrations/krisp").send({});
    expect(created.status).toBe(201);

    const source = await prisma.sourceRecord.create({
      data: {
        connectionId: created.body.id,
        providerObjectId: `mtg_review_${stamp}`,
        processingState: "processed",
        eligibleTitle: "Label sync",
        startedAt: new Date(),
        meetingMaybes: ["Follow up with Dana on the contract", "Look into the Q3 report"],
        meetingNotes: ["Royalty report moves to quarterly"],
      },
    });

    const list = await agentA.get("/api/integrations/meeting-review");
    expect(list.status).toBe(200);
    expect(list.body).toEqual([
      expect.objectContaining({
        sourceId: source.id,
        title: "Label sync",
        maybes: ["Follow up with Dana on the contract", "Look into the Q3 report"],
        notes: ["Royalty report moves to quarterly"],
      }),
    ]);
    expect((await agentB.get("/api/integrations/meeting-review")).body).toEqual([]);

    // Someone else can't add or clear it.
    const foreign = await agentB
      .post(`/api/integrations/meeting-review/${source.id}/add`)
      .send({ kind: "maybe", text: "Follow up with Dana on the contract" });
    expect(foreign.status).toBe(404);
    expect((await agentB.post(`/api/integrations/meeting-review/${source.id}/done`)).status).toBe(404);

    const added = await agentA
      .post(`/api/integrations/meeting-review/${source.id}/add`)
      .send({ kind: "maybe", text: "Follow up with Dana on the contract" });
    expect(added.status).toBe(200);
    const task = await prisma.task.findUnique({ where: { id: added.body.taskId } });
    expect(task?.title).toBe("Follow up with Dana on the contract");
    expect(task?.notes).toContain("From: Label sync");

    // A note becomes a task; its full sentence stays in the notes when the title is shorter.
    const fromNote = await agentA
      .post(`/api/integrations/meeting-review/${source.id}/add`)
      .send({ kind: "note", text: "Royalty report moves to quarterly", title: "Move royalty report to quarterly" });
    expect(fromNote.status).toBe(200);
    const noteTask = await prisma.task.findUnique({ where: { id: fromNote.body.taskId } });
    expect(noteTask?.title).toBe("Move royalty report to quarterly");
    expect(noteTask?.notes).toContain("Royalty report moves to quarterly");

    // Notes can't be dismissed one by one; maybes can.
    expect((await agentA.post(`/api/integrations/meeting-review/${source.id}/dismiss`).send({ kind: "note", text: "x" })).status).toBe(400);
    const dismissed = await agentA
      .post(`/api/integrations/meeting-review/${source.id}/dismiss`)
      .send({ kind: "maybe", text: "Look into the Q3 report" });
    expect(dismissed.status).toBe(200);

    const again = await agentA
      .post(`/api/integrations/meeting-review/${source.id}/add`)
      .send({ kind: "maybe", text: "Look into the Q3 report" });
    expect(again.status).toBe(404);

    // Everything handled, so the meeting drops off.
    expect((await agentA.get("/api/integrations/meeting-review")).body).toEqual([]);

    // Done hides a meeting that still has lines.
    const other = await prisma.sourceRecord.create({
      data: {
        connectionId: created.body.id,
        providerObjectId: `mtg_review_b_${stamp}`,
        processingState: "processed",
        eligibleTitle: "Weekly",
        startedAt: new Date(),
        meetingNotes: ["Budget is final"],
      },
    });
    expect((await agentA.get("/api/integrations/meeting-review")).body).toHaveLength(1);
    expect((await agentA.post(`/api/integrations/meeting-review/${other.id}/done`)).status).toBe(200);
    expect((await agentA.get("/api/integrations/meeting-review")).body).toEqual([]);
    const kept = await prisma.sourceRecord.findUnique({ where: { id: other.id } });
    expect(kept?.meetingNotes).toEqual(["Budget is final"]);
  });
});

describe("re-scan a meeting", () => {
  it("queues the meeting again and brings it back into Pending", async () => {
    const agent = request.agent(app);
    const agentB = request.agent(app);
    const email = `rescan-${stamp}@example.com`;
    const emailOther = `rescan-b-${stamp}@example.com`;
    try {
      expect((await agent.post("/api/auth/register").send({ email, password: "password123", displayName: "R", timezone: "UTC" })).status).toBe(201);
      expect((await agentB.post("/api/auth/register").send({ email: emailOther, password: "password123", displayName: "S", timezone: "UTC" })).status).toBe(201);
      process.env.INTEGRATION_CREDENTIAL_KEY =
        process.env.INTEGRATION_CREDENTIAL_KEY || "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
      const created = await agent.post("/api/integrations/krisp").send({});
      const source = await prisma.sourceRecord.create({
        data: {
          connectionId: created.body.id,
          providerObjectId: `mtg_rescan_${stamp}`,
          processingState: "processed",
          eligibleTitle: "Old sync",
          startedAt: new Date(),
          meetingNotes: ["Budget is final"],
          reviewedAt: new Date(),
        },
      });

      expect((await agentB.post(`/api/integrations/meeting-review/${source.id}/rescan`)).status).toBe(404);

      const res = await agent.post(`/api/integrations/meeting-review/${source.id}/rescan`);
      expect(res.status).toBe(202);
      const job = await prisma.processingJob.findUnique({ where: { id: res.body.jobId } });
      expect(job?.state).toBe("queued");
      expect(job?.sourceId).toBe(source.id);

      // Asking twice doesn't queue a second read.
      const again = await agent.post(`/api/integrations/meeting-review/${source.id}/rescan`);
      expect(again.body.jobId).toBe(res.body.jobId);

      const after = await prisma.sourceRecord.findUnique({ where: { id: source.id } });
      expect(after?.reviewedAt).toBeNull();
    } finally {
      await prisma.user.deleteMany({ where: { email: { in: [email, emailOther] } } });
    }
  });
});
