import { describe, it, expect, afterAll } from "vitest";
import request from "supertest";
import { createApp } from "../src/index.js";
import { prisma } from "../src/db/client.js";
import { generateIngestToken, hashIngestToken } from "../src/lib/ingestToken.js";

const app = createApp();
const email = `ingest-${Date.now()}@example.com`;
const token = generateIngestToken();

async function userId(): Promise<string> {
  const user = await prisma.user.findUnique({ where: { email } });
  if (!user) throw new Error("missing test user");
  return user.id;
}

afterAll(async () => {
  const user = await prisma.user.findUnique({ where: { email } });
  if (user) await prisma.user.delete({ where: { id: user.id } });
  await prisma.$disconnect();
});

describe("meeting ingest", () => {
  it("rejects a missing or unknown token", async () => {
    const agent = request.agent(app);
    const registered = await agent
      .post("/api/auth/register")
      .send({ email, password: "password123", displayName: "Ingest", timezone: "America/New_York" });
    expect(registered.status).toBe(201);

    await prisma.ingestToken.create({
      data: { userId: registered.body.id, tokenHash: hashIngestToken(token) },
    });

    const missing = await request(app).post("/api/ingest/meetings").send({ tasks: [] });
    expect(missing.status).toBe(401);

    const unknown = await request(app)
      .post("/api/ingest/meetings")
      .set("Authorization", "Bearer tr_ingest_nope")
      .send({ tasks: [] });
    expect(unknown.status).toBe(401);
  });

  it("creates a Work / Later task and a retry does not duplicate or reopen it", async () => {
    const agent = request.agent(app);
    const login = await agent.post("/api/auth/login").send({ email, password: "password123" });
    expect(login.status).toBe(200);

    const work = await agent.post("/api/buckets").send({ name: "Work", color: "#112233" });
    expect(work.status).toBe(201);

    const body = {
      tasks: [
        {
          externalId: "MT-001",
          title: "Send Sean the report",
          notes: "Next: verify the period.\nTiming: No date stated.",
        },
      ],
    };

    const created = await request(app)
      .post("/api/ingest/meetings")
      .set("Authorization", `Bearer ${token}`)
      .send(body);
    expect(created.status).toBe(200);
    expect(created.body.results).toEqual([
      { externalId: "MT-001", taskId: expect.any(String), result: "created" },
    ]);

    const taskId = created.body.results[0].taskId as string;
    const fetched = await agent.get(`/api/tasks/${taskId}`);
    expect(fetched.body.bucketId).toBe(work.body.id);
    expect(fetched.body.status).toBe("active");
    expect(fetched.body.origin).toBe("import");
    expect(fetched.body.attentionDate).toBeNull();
    expect(fetched.body.hardDeadline).toBeNull();
    expect(fetched.body.externalKey).toBe("MT-001");
    expect(fetched.body.notes).toContain("Next: verify the period.");

    const later = await agent.get("/api/tasks?view=later");
    expect(later.body.tasks.some((task: { id: string }) => task.id === taskId)).toBe(true);
    const today = await agent.get("/api/tasks?view=today");
    expect(today.body.tasks.some((task: { id: string }) => task.id === taskId)).toBe(false);

    const renamed = {
      tasks: [{ externalId: "MT-001", title: "A different title that must not stick" }],
    };
    const again = await request(app)
      .post("/api/ingest/meetings")
      .set("Authorization", `Bearer ${token}`)
      .send(renamed);
    expect(again.status).toBe(200);
    expect(again.body.results[0].result).toBe("exists");
    expect(again.body.results[0].taskId).toBe(taskId);

    const still = await agent.get(`/api/tasks/${taskId}`);
    expect(still.body.title).toBe("Send Sean the report");

    const buckets = await agent.get("/api/buckets");
    expect(buckets.body.filter((bucket: { name: string }) => bucket.name.trim().toLowerCase() === "work")).toHaveLength(1);

    const done = await agent.post(`/api/tasks/${taskId}/complete`);
    expect(done.status).toBe(200);
    const retry = await request(app)
      .post("/api/ingest/meetings")
      .set("Authorization", `Bearer ${token}`)
      .send(body);
    expect(retry.body.results[0].result).toBe("exists");
    const after = await agent.get(`/api/tasks/${taskId}`);
    expect(after.body.status).toBe("completed");

    const stored = await prisma.ingestToken.findFirst({ where: { userId: await userId() } });
    expect(stored?.lastUsedAt).toBeTruthy();
  });

  it("rejects a revoked token and a bad id", async () => {
    const id = await userId();
    await prisma.ingestToken.updateMany({ where: { userId: id }, data: { revokedAt: new Date() } });

    const revoked = await request(app)
      .post("/api/ingest/meetings")
      .set("Authorization", `Bearer ${token}`)
      .send({ tasks: [] });
    expect(revoked.status).toBe(401);

    await prisma.ingestToken.updateMany({ where: { userId: id }, data: { revokedAt: null } });

    const bad = await request(app)
      .post("/api/ingest/meetings")
      .set("Authorization", `Bearer ${token}`)
      .send({ tasks: [{ externalId: "task-1", title: "Nope" }] });
    expect(bad.status).toBe(400);
  });
});
