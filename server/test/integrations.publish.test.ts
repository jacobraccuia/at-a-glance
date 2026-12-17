import { describe, it, expect, afterAll } from "vitest";
import { prisma } from "../src/db/client.js";
import { publishCandidateToTask } from "../src/lib/integrations/publish.js";
import { isExcludedByMetadata } from "../src/lib/integrations/scope.js";
import { addDaysToDateString, getCurrentDateInTimeZone, startOfDayInTimeZone } from "../src/lib/timezone.js";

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
        description: "Blackstone asked for the updated model before the Monday call.",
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
    expect(task?.notes?.startsWith("Blackstone asked for the updated model")).toBe(true);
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

  it("puts tasks in the integration's bucket with its default deadline", async () => {
    const user = await prisma.user.create({
      data: {
        email: `defaults-${email}`,
        passwordHash: "x",
        displayName: "Defaults",
        preferences: { create: { timezone: "America/New_York" } },
        buckets: { create: [{ name: "Main", isDefault: true }, { name: "Clients" }] },
      },
      include: { buckets: true },
    });
    const clients = user.buckets.find((b) => b.name === "Clients")!;
    try {
      const connection = await prisma.integrationConnection.create({
        data: {
          userId: user.id,
          provider: "gmail",
          mode: "live",
          legacyWriterRetired: true,
          defaultBucketId: clients.id,
          defaultDueDays: 3,
        },
      });
      const source = await prisma.sourceRecord.create({
        data: { connectionId: connection.id, providerObjectId: "msg_defaults", processingState: "processed" },
      });
      const candidate = await prisma.candidate.create({
        data: { userId: user.id, sourceId: source.id, title: "Send the deck", group: "my_actions" },
      });
      const preview = {
        title: "Send the deck",
        nextStep: null,
        contact: null,
        description: null,
        outcome: "publish" as const,
        reason: "test",
      };
      const result = await publishCandidateToTask({
        userId: user.id,
        candidateId: candidate.id,
        sourceId: source.id,
        preview,
        actor: "system",
        reason: "test",
      });
      expect(result.ok).toBe(true);
      if (!result.ok) return;
      const task = await prisma.task.findUnique({ where: { id: result.taskId } });
      expect(task?.bucketId).toBe(clients.id);
      expect(task?.deadlineSource).toBe("inferred");
      const today = getCurrentDateInTimeZone("America/New_York");
      expect(task?.hardDeadline?.toISOString()).toBe(
        startOfDayInTimeZone(addDaysToDateString(today, 3), "America/New_York").toISOString()
      );

      // An archived bucket falls back to Work, and no deadline means none.
      await prisma.bucket.update({ where: { id: clients.id }, data: { archivedAt: new Date() } });
      await prisma.integrationConnection.update({ where: { id: connection.id }, data: { defaultDueDays: null } });
      const second = await prisma.candidate.create({
        data: { userId: user.id, sourceId: source.id, title: "Book the room", group: "my_actions" },
      });
      const next = await publishCandidateToTask({
        userId: user.id,
        candidateId: second.id,
        sourceId: source.id,
        preview: { ...preview, title: "Book the room" },
        actor: "system",
        reason: "test",
      });
      if (!next.ok) throw new Error("publish failed");
      const fallback = await prisma.task.findUnique({ where: { id: next.taskId }, include: { bucket: true } });
      expect(fallback?.bucket?.name).toBe("Work");
      expect(fallback?.hardDeadline).toBeNull();
    } finally {
      await prisma.user.delete({ where: { id: user.id } });
    }
  });
});
