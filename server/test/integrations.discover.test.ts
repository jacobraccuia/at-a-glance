import { describe, it, expect, afterAll, vi } from "vitest";
import { prisma } from "../src/db/client.js";

const meetings: Array<{ providerObjectId: string; title: string; startedAt: string | null; ownership: string }> = [];

vi.mock("../src/lib/integrations/adapters.js", () => ({
  adapterFor: () => ({
    discoverPage: async () => ({ nextCursor: null, items: meetings }),
  }),
}));

const { scanHistory } = await import("../src/lib/integrations/discover.js");
const { PIPELINE_VERSION } = await import("../src/lib/integrations/queue.js");

const email = `discover-${Date.now()}@example.com`;

afterAll(async () => {
  await prisma.user.deleteMany({ where: { email } });
  await prisma.$disconnect();
});

describe("Krisp scan", () => {
  it("waits for a start time, recovers a wrongly excluded meeting, and redoes recent old-pipeline meetings once", async () => {
    const user = await prisma.user.create({
      data: { email, passwordHash: "x", displayName: "Scanner", preferences: { create: { timezone: "America/Los_Angeles" } } },
    });
    const connection = await prisma.integrationConnection.create({
      data: { userId: user.id, provider: "krisp", mode: "shadow" },
    });
    const now = new Date().toISOString();

    // 1. A meeting listed before it has a start time is not filed away.
    meetings.splice(0, meetings.length, { providerObjectId: "m_live", title: "Standup", startedAt: null, ownership: "owned" });
    await scanHistory("krisp", connection.id, "key", undefined, "America/Los_Angeles", 1);
    expect(await prisma.sourceRecord.count({ where: { connectionId: connection.id } })).toBe(0);

    // 2. A meeting an older scan wrongly marked "before December 1" is queued again.
    const stuck = await prisma.sourceRecord.create({
      data: { connectionId: connection.id, providerObjectId: "m_stuck", processingState: "excluded", exclusionState: "before_dec_1" },
    });
    // 3. A recent meeting processed by the old pipeline is redone; an old one is not.
    const recent = await prisma.sourceRecord.create({
      data: { connectionId: connection.id, providerObjectId: "m_recent", processingState: "processed", startedAt: new Date(now) },
    });
    const old = await prisma.sourceRecord.create({
      data: { connectionId: connection.id, providerObjectId: "m_old", processingState: "processed", startedAt: new Date("2026-12-02T18:00:00Z") },
    });
    for (const source of [recent, old]) {
      await prisma.processingJob.create({
        data: { connectionId: connection.id, sourceId: source.id, pipelineVersion: "integrations-v1", promptVersion: "x", state: "processed" },
      });
    }

    meetings.splice(
      0,
      meetings.length,
      { providerObjectId: "m_live", title: "Standup", startedAt: now, ownership: "owned" },
      { providerObjectId: "m_stuck", title: "Planning", startedAt: now, ownership: "owned" },
      { providerObjectId: "m_recent", title: "Recent", startedAt: now, ownership: "owned" },
      { providerObjectId: "m_old", title: "Old", startedAt: "2026-12-02T18:00:00Z", ownership: "owned" }
    );
    await scanHistory("krisp", connection.id, "key", undefined, "America/Los_Angeles", 1);

    const queued = await prisma.processingJob.findMany({
      where: { connectionId: connection.id, pipelineVersion: PIPELINE_VERSION, state: "queued" },
      include: { source: true },
    });
    expect(queued.map((job) => job.source.providerObjectId).sort()).toEqual(["m_live", "m_recent", "m_stuck"]);
    const fixed = await prisma.sourceRecord.findUniqueOrThrow({ where: { id: stuck.id } });
    expect(fixed.processingState).toBe("queued");
    expect(fixed.exclusionState).toBeNull();

    // Scanning again does not queue a second copy.
    await scanHistory("krisp", connection.id, "key", undefined, "America/Los_Angeles", 1);
    expect(await prisma.processingJob.count({ where: { connectionId: connection.id, state: "queued" } })).toBe(3);
  });
});
