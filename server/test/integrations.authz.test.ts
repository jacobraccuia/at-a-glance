import { describe, it, expect, afterAll } from "vitest";
import request from "supertest";
import { createApp } from "../src/index.js";
import { prisma } from "../src/db/client.js";

const app = createApp();
const stamp = Date.now();
const emailA = `int-a-${stamp}@example.com`;
const emailB = `int-b-${stamp}@example.com`;

afterAll(async () => {
  await prisma.user.deleteMany({ where: { email: { in: [emailA, emailB] } } });
  await prisma.$disconnect();
});

describe("integration authorization", () => {
  it("rejects cross-account task and candidate access by id swap", async () => {
    const agentA = request.agent(app);
    const agentB = request.agent(app);

    const regA = await agentA
      .post("/api/auth/register")
      .send({ email: emailA, password: "password123", displayName: "User A", timezone: "UTC" });
    expect(regA.status).toBe(201);

    const regB = await agentB
      .post("/api/auth/register")
      .send({ email: emailB, password: "password123", displayName: "User B", timezone: "UTC" });
    expect(regB.status).toBe(201);

    const task = await agentA.post("/api/tasks").send({ title: "Contact Blackstone", status: "active" });
    expect(task.status).toBe(201);

    const foreignTask = await agentB.get(`/api/tasks/${task.body.id}`);
    expect(foreignTask.status).toBe(404);

    const unknownTask = await agentB.get(`/api/tasks/00000000-0000-0000-0000-000000000000`);
    expect(unknownTask.status).toBe(404);
    expect(foreignTask.body).toEqual(unknownTask.body);

    process.env.INTEGRATION_CREDENTIAL_KEY =
      process.env.INTEGRATION_CREDENTIAL_KEY || "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    const created = await agentA.post("/api/integrations/krisp").send({});
    expect(created.status).toBe(201);

    const foreignConnection = await agentB.get(`/api/integrations/${created.body.id}/sources`);
    expect(foreignConnection.status).toBe(404);

    const connection = await prisma.integrationConnection.findUnique({ where: { id: created.body.id } });
    expect(connection).toBeTruthy();

    const source = await prisma.sourceRecord.create({
      data: {
        connectionId: created.body.id,
        providerObjectId: "mtg_authz_1",
        processingState: "processed",
        eligibleTitle: "Publisher sync",
        meetingNotes: ["Royalty report moves to quarterly"],
      },
    });

    const ownNotes = await agentA.get("/api/integrations/meeting-notes");
    expect(ownNotes.status).toBe(200);
    expect(ownNotes.body).toEqual([
      expect.objectContaining({ sourceId: source.id, title: "Publisher sync", notes: ["Royalty report moves to quarterly"] }),
    ]);
    const foreignNotes = await agentB.get("/api/integrations/meeting-notes");
    expect(foreignNotes.status).toBe(200);
    expect(foreignNotes.body).toEqual([]);
    const candidate = await prisma.candidate.create({
      data: {
        userId: regA.body.id,
        sourceId: source.id,
        title: "Contact Blackstone",
        group: "my_actions",
        evidence: { quote: "SECRET_QUOTE_SHOULD_NOT_LEAK" },
        publishedTitle: "Contact Blackstone",
        publicationOutcome: "review",
        reviewState: "pending",
      },
    });

    const listA = await agentA.get("/api/integrations/candidates");
    expect(listA.status).toBe(200);
    const mine = listA.body.find((row: { id: string }) => row.id === candidate.id);
    expect(mine.publishedPreview.title).toBe("Contact Blackstone");
    expect(mine.mine).toBe(true);
    expect(mine.evidence).toEqual({ quote: "SECRET_QUOTE_SHOULD_NOT_LEAK" });

    const listB = await agentB.get("/api/integrations/candidates");
    expect(listB.status).toBe(200);
    expect(listB.body.find((row: { id: string }) => row.id === candidate.id)).toBeUndefined();

    const decideB = await agentB.post(`/api/integrations/candidates/${candidate.id}/decide`).send({ action: "dismiss" });
    expect(decideB.status).toBe(404);
  });
});
