import { describe, it, expect, afterAll } from "vitest";
import { prisma } from "../src/db/client.js";
import { publishCandidateToTask } from "../src/lib/integrations/publish.js";
import { isExcludedByMetadata } from "../src/lib/integrations/scope.js";

const email = `pub-${Date.now()}@example.com`;

afterAll(async () => {
  await prisma.user.deleteMany({ where: { email } });
  await prisma.$disconnect();
});

describe("publish and exclusion", () => {
  it("publishes allowed fields only and excludes configured titles", async () => {
    expect(isExcludedByMetadata("Therapy check-in", { titleContains: ["therapy"] })).toBe(true);
    expect(isExcludedByMetadata("Publisher sync", { titleContains: ["therapy"] })).toBe(false);

    const user = await prisma.user.create({
      data: {
        email,
        passwordHash: "x",
        displayName: "Publisher",
        preferences: { create: { timezone: "UTC" } },
        buckets: { create: { name: "Main", isDefault: true } },
      },
    });
    const connection = await prisma.integrationConnection.create({
      data: { userId: user.id, provider: "krisp", mode: "live", legacyWriterRetired: true },
    });
    const source = await prisma.sourceRecord.create({
      data: { connectionId: connection.id, providerObjectId: "mtg_pub", processingState: "processed" },
    });
    const candidate = await prisma.candidate.create({
      data: {
        userId: user.id,
        sourceId: source.id,
        title: "Contact Blackstone",
        nextStep: "Contact Blackstone",
        group: "my_actions",
        evidence: { quote: "RESTRICTED_EVIDENCE_TEXT" },
        publishedTitle: "Contact Blackstone",
        publicationOutcome: "publish",
        reviewState: "approved",
      },
    });

    const result = await publishCandidateToTask({
      userId: user.id,
      candidateId: candidate.id,
      sourceId: source.id,
      preview: {
        title: "Contact Blackstone",
        nextStep: "Contact Blackstone",
        contact: "Blackstone",
        description: null,
        outcome: "publish",
        reason: "test",
      },
      actor: "user",
      reason: "test",
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;

    const task = await prisma.task.findUnique({
      where: { id: result.taskId },
      include: { bucket: true },
    });
    expect(task?.title).toBe("Contact Blackstone");
    expect(task?.notes).toContain("Contact Blackstone");
    expect(task?.notes).not.toContain("RESTRICTED_EVIDENCE_TEXT");
    expect(task?.bucket?.name).toBe("Work");
    expect(task?.attentionDate).toBeNull();

    const again = await publishCandidateToTask({
      userId: user.id,
      candidateId: candidate.id,
      sourceId: source.id,
      preview: {
        title: "Contact Blackstone",
        nextStep: "Contact Blackstone",
        contact: "Blackstone",
        description: null,
        outcome: "publish",
        reason: "test",
      },
      actor: "user",
      reason: "test",
    });
    expect(again.ok).toBe(true);
    if (!again.ok) return;
    expect(again.created).toBe(false);

    const count = await prisma.task.count({ where: { userId: user.id, title: "Contact Blackstone" } });
    expect(count).toBe(1);
  });
});
