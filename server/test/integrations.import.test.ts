import { describe, it, expect, afterAll } from "vitest";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { prisma } from "../src/db/client.js";
import { importLedger } from "../src/lib/integrations/importLedger.js";

const dir = path.dirname(fileURLToPath(import.meta.url));
const ledgerPath = path.join(dir, "fixtures/synthetic-ledger.json");
const ackPath = path.join(dir, "fixtures/synthetic-ack.json");
const email = `import-${Date.now()}@example.com`;

afterAll(async () => {
  await prisma.user.deleteMany({ where: { email } });
  await prisma.$disconnect();
});

describe("ledger import", () => {
  it("dry-runs and then imports without recreating acked tasks", async () => {
    const user = await prisma.user.create({
      data: {
        email,
        passwordHash: "x",
        displayName: "Importer",
        preferences: { create: { timezone: "UTC" } },
        buckets: { create: { name: "Main", isDefault: true } },
      },
    });

    const existing = await prisma.task.create({
      data: {
        userId: user.id,
        title: "Contact Blackstone",
        status: "active",
        origin: "import",
        externalKey: "MT-9001",
      },
    });

    const dry = await importLedger({
      userId: user.id,
      ledgerPath,
      ackPath,
      dryRun: true,
    });
    expect(dry.ackCount).toBe(2);
    expect(dry.linkedExisting).toContain("MT-9001");
    expect(dry.cleanupNeeded.some((row) => row.externalId === "MT-9002")).toBe(true);

    const applied = await importLedger({
      userId: user.id,
      ledgerPath,
      ackPath,
      dryRun: false,
    });
    expect(applied.importedCandidates).toBe(3);

    const again = await importLedger({
      userId: user.id,
      ledgerPath,
      ackPath,
      dryRun: false,
    });
    expect(again.importedCandidates).toBe(3);

    const candidates = await prisma.candidate.findMany({ where: { userId: user.id } });
    expect(candidates).toHaveLength(3);

    const tasks = await prisma.task.findMany({ where: { userId: user.id, externalKey: { startsWith: "MT-9" } } });
    expect(tasks).toHaveLength(1);
    expect(tasks[0].id).toBe(existing.id);
    expect(tasks[0].notes).toBeNull();

    const ackedSensitive = candidates.find((c) => c.legacyExternalId === "MT-9002");
    expect(ackedSensitive?.group).toBe("needs_review");
    expect(ackedSensitive?.publicationOutcome).toBe("keep_restricted");
  });
});
