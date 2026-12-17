import { describe, it, expect, afterAll, beforeAll } from "vitest";
import request from "supertest";
import type { TaskPrep } from "@prisma/client";
import { createApp } from "../src/index.js";
import { prisma } from "../src/db/client.js";
import {
  PREP_STALE_MS,
  buildPrepRequest,
  completePrep,
  mergePrepNote,
  notesWithoutPrep,
  parsePrepOutput,
  prepInstructions,
  serializePrep,
  type PrepResult,
} from "../src/lib/prep/prep.js";

const sample = {
  summary: "Call Park Slope Dermatology first; confirm they take your plan.",
  overview: "Find a dermatologist, check your network, then book.",
  options: [{ title: "Park Slope Dermatology", detail: "Good reviews.", url: "https://example.com/derm" }],
  steps: [
    { title: "Check your plan", detail: "Use the insurer's search.", url: null },
    { title: "", detail: "dropped because it has no title", url: null },
  ],
  tips: ["  Ask about   new patient waits. "],
  links: [
    { title: "Insurer search", url: "https://example.com/find" },
    { title: "Bad link", url: "javascript:alert(1)" },
  ],
  caveats: ["I can't confirm network status."],
  questions: ["Which insurer do you have?"],
};

describe("prep notes", () => {
  it("adds a Prep line after the person's notes", () => {
    expect(mergePrepNote("Bring ID", "Call them.")).toBe("Bring ID\n\nPrep: Call them.");
    expect(mergePrepNote(null, "Call them.")).toBe("Prep: Call them.");
  });

  it("replaces the earlier Prep line instead of stacking them", () => {
    const once = mergePrepNote("Bring ID", "First.");
    expect(mergePrepNote(once, "Second.")).toBe("Bring ID\n\nPrep: Second.");
    expect(notesWithoutPrep(once)).toBe("Bring ID");
  });
});

describe("prep output", () => {
  it("reads the model's JSON, drops bad links and empty steps", () => {
    const result = parsePrepOutput("```json\n" + JSON.stringify(sample) + "\n```")!;
    expect(result.summary).toContain("Park Slope");
    expect(result.steps).toHaveLength(1);
    expect(result.steps[0].url).toBeNull();
    expect(result.links.map((l) => l.title)).toEqual(["Insurer search"]);
    expect(result.tips).toEqual(["Ask about new patient waits."]);
  });

  it("returns null for text that is not the schema", () => {
    expect(parsePrepOutput("sorry, I can't help")).toBeNull();
    expect(parsePrepOutput('{"summary": 3}')).toBeNull();
  });

  it("asks for web search and is honest about insurance", () => {
    const body = buildPrepRequest(
      {
        mode: "full",
        title: "Book dermatologist",
        notes: "Need one in network\n\nPrep: old line",
        bucketName: "Personal",
        attentionDate: null,
        hardDeadline: null,
        context: "Brooklyn, Aetna",
        timezone: "America/New_York",
      },
      "test-model",
    ) as { tools: Array<{ type: string }>; input: Array<{ content: Array<{ text: string }> }> };
    expect(body.tools[0].type).toBe("web_search");
    const userText = body.input[1].content[0].text;
    expect(userText).toContain("Brooklyn, Aetna");
    expect(userText).not.toContain("old line");
    expect(prepInstructions("short")).toContain("Never say a provider is in network");
    expect(prepInstructions("full")).toContain("A-to-Z");
  });

  it("reports a run stuck past the stale window as failed", () => {
    const old = new Date(Date.now() - PREP_STALE_MS - 1000);
    const row = { id: "p", mode: "short", status: "running", context: null, result: null, error: null, updatedAt: old } as unknown as TaskPrep;
    expect(serializePrep(row)!.status).toBe("failed");
  });
});

describe("prep routes", () => {
  const app = createApp();
  const email = `vitest-prep-${Date.now()}@example.com`;
  let agent: ReturnType<typeof request.agent>;
  let taskId = "";

  beforeAll(async () => {
    agent = request.agent(app);
    await agent.post("/api/auth/register").send({ email, password: "password123", displayName: "Prep", timezone: "UTC" });
    const created = await agent.post("/api/tasks").send({ title: "Book dermatologist", notes: "No derm yet" });
    taskId = created.body.id ?? created.body.task?.id ?? created.body.tasks?.[0]?.id;
  });

  afterAll(async () => {
    const user = await prisma.user.findUnique({ where: { email } });
    if (user) await prisma.user.delete({ where: { id: user.id } });
    await prisma.$disconnect();
  });

  it("starts a run, then saves the result and the notes line", async () => {
    expect(taskId).toBeTruthy();
    const empty = await agent.get(`/api/tasks/${taskId}/prep`);
    expect(empty.status).toBe(200);
    expect(empty.body.short).toBeNull();

    const started = await agent.post(`/api/tasks/${taskId}/prep`).send({ mode: "short", context: "Brooklyn" });
    expect(started.status).toBe(202);
    expect(started.body.short.status).toBe("running");
    expect(started.body.short.context).toBe("Brooklyn");

    // The route starts a real run in the background. With no model key it fails on its own;
    // wait for that so it cannot race the fake run below.
    let row = await prisma.taskPrep.findUniqueOrThrow({ where: { taskId_mode: { taskId, mode: "short" } } });
    for (let i = 0; i < 100 && row.status === "running"; i += 1) {
      await new Promise((resolve) => setTimeout(resolve, 20));
      row = await prisma.taskPrep.findUniqueOrThrow({ where: { id: row.id } });
    }

    // Run the research step directly with a fake model so the test makes no network calls.
    await prisma.taskPrep.update({ where: { id: row.id }, data: { status: "running", error: null } });
    await completePrep(row.id, async () => ({ ok: true, result: parsePrepOutput(JSON.stringify(sample)) as PrepResult, modelId: "fake" }));

    const done = await agent.get(`/api/tasks/${taskId}/prep`);
    expect(done.body.short.status).toBe("done");
    expect(done.body.short.result.options[0].title).toBe("Park Slope Dermatology");
    expect(done.body.notes).toBe(`No derm yet\n\nPrep: ${sample.summary}`);
  });

  it("shows the Prep state on the task in lists", async () => {
    const list = await agent.get("/api/tasks?view=all");
    const rows = Array.isArray(list.body) ? list.body : list.body.tasks ?? [];
    const row = rows.find((t: { id: string }) => t.id === taskId);
    expect(row?.preps).toEqual([expect.objectContaining({ mode: "short", status: "done" })]);
  });

  it("turns a step into its own task once", async () => {
    const res = await agent.post(`/api/tasks/${taskId}/prep/steps`).send({ mode: "short", index: 0 });
    expect(res.status).toBe(201);
    expect(res.body.task.title).toBe("Check your plan");
    expect(res.body.task.notes).toContain("Step from: Book dermatologist");
    expect(res.body.short.result.added).toEqual([0]);

    const again = await agent.post(`/api/tasks/${taskId}/prep/steps`).send({ mode: "short", index: 0 });
    expect(again.status).toBe(409);
    const missing = await agent.post(`/api/tasks/${taskId}/prep/steps`).send({ mode: "short", index: 9 });
    expect(missing.status).toBe(404);
    const noFull = await agent.post(`/api/tasks/${taskId}/prep/steps`).send({ mode: "full", index: 0 });
    expect(noFull.status).toBe(404);
  });

  it("rejects an unknown mode and another person's task", async () => {
    const bad = await agent.post(`/api/tasks/${taskId}/prep`).send({ mode: "huge" });
    expect(bad.status).toBe(400);
    const missing = await agent.get(`/api/tasks/00000000-0000-0000-0000-000000000000/prep`);
    expect(missing.status).toBe(404);
  });
});
