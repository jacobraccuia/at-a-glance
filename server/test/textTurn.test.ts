import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const calls: Array<Record<string, unknown>> = [];
const summaries: Array<Record<string, unknown>> = [];
const replies: Array<{ id: string; outputText: string; calls: Array<{ callId: string; name: string; arguments: string }> }> = [];

vi.mock("../src/lib/assistant/live/openaiHttp.js", () => ({
  liveKey: () => "test-key",
  createResponse: vi.fn(async (body: Record<string, unknown>) => {
    if (!body.tools) {
      summaries.push(body);
      return { id: "s", outputText: '{"title":"Chat","carryForward":"Talked about milk.","memories":[]}', calls: [], inputTokens: 0, outputTokens: 0 };
    }
    calls.push(body);
    const next = replies.shift() ?? { id: `r${calls.length}`, outputText: "Okay.", calls: [] };
    return { ...next, inputTokens: 0, outputTokens: 0 };
  }),
}));

const { prisma } = await import("../src/db/client.js");
const { textTurn } = await import("../src/lib/assistant/live/sessions.js");
const { executeTool } = await import("../src/lib/assistant/live/tools.js");
const { rememberBucketChoice } = await import("../src/lib/assistant/bucketLessons.js");

const email = `textturn-${Date.now()}@example.com`;
let userId = "";

beforeAll(async () => {
  const user = await prisma.user.create({ data: { email, displayName: "Text Turn" } });
  userId = user.id;
});

afterAll(async () => {
  await prisma.user.delete({ where: { id: userId } });
  await prisma.$disconnect();
});

beforeEach(() => {
  calls.length = 0;
  replies.length = 0;
});

describe("typed chat with the assistant", () => {
  it("always sends the newest message, even in a long conversation", async () => {
    let conversationId: string | undefined;
    for (let i = 1; i <= 10; i++) {
      const result = await textTurn(userId, `message number ${i}`, conversationId);
      conversationId = result.conversationId;
    }
    const last = calls[calls.length - 1];
    const input = last.input as Array<{ role: string; content: string }>;
    expect(input[input.length - 1]).toEqual({ role: "user", content: "message number 10" });
    expect(input.some((row) => row.content === "message number 1")).toBe(true);
    // Typed chat has no hang-up, so it is summarized along the way.
    await vi.waitFor(() => expect(summaries.length).toBe(2));
    const summarized = String((summaries[summaries.length - 1].input as Array<{ content: string }>)[0].content);
    expect(summarized).toMatch(/message number 10/);
  });

  it("keeps instructions and tools on the round after a tool call", async () => {
    replies.push(
      { id: "a", outputText: "", calls: [{ callId: "c1", name: "create_task", arguments: JSON.stringify({ title: "Buy oat milk" }) }] },
      { id: "b", outputText: "Added Buy oat milk.", calls: [] },
    );
    const result = await textTurn(userId, "I need to buy oat milk");
    expect(calls).toHaveLength(2);
    expect(calls[1].previous_response_id).toBe("a");
    expect(calls[1].instructions).toBe(calls[0].instructions);
    expect(calls[1].tools).toEqual(calls[0].tools);
    expect(String(calls[0].instructions)).toMatch(/typed chat/);
    expect(result.tasksChanged).toBe(true);
    expect(result.executed.map((row) => row.type)).toEqual(["create_task"]);
    expect(result.message.content).toBe("Added Buy oat milk.");

    const again = await textTurn(userId, "what's on today?");
    expect(String(calls[2].instructions)).toMatch(/Buy oat milk/);
    expect(again.executed).toEqual([]);
  });

  it("gives typed chat the chosen personality", async () => {
    await textTurn(userId, "hi");
    expect(String(calls[0].instructions)).toMatch(/You are Puck/);
  });
});

describe("Puck's task tools", () => {
  it("completes the open task when an old finished one has the same name", async () => {
    const first = await executeTool(userId, "create_task", JSON.stringify({ title: "Return the library book" }));
    await executeTool(userId, "complete_task", JSON.stringify({ taskId: first.taskId }));
    const second = await executeTool(userId, "create_task", JSON.stringify({ title: "Return the library book" }));
    const done = await executeTool(userId, "complete_task", JSON.stringify({ query: "Return the library book" }));
    expect(done.ok).toBe(true);
    expect(done.taskId).toBe(second.taskId);
    expect(done.undo).toEqual({ kind: "complete", taskId: second.taskId });

    const reopened = await executeTool(userId, "reopen_task", JSON.stringify({ query: "Return the library book" }));
    expect(reopened.ok).toBe(false); // two finished ones now: ask, don't guess
  });

  it("puts a task in the bucket they named, over a learned bucket", async () => {
    const work = await prisma.bucket.create({ data: { userId, name: "Work" } });
    const house = await prisma.bucket.create({ data: { userId, name: "House" } });
    await rememberBucketChoice(userId, "Call the plumber", work.id);
    const made = await executeTool(userId, "create_task", JSON.stringify({ title: "Call the plumber", bucketName: "House" }));
    const task = await prisma.task.findUniqueOrThrow({ where: { id: made.taskId! } });
    expect(task.bucketId).toBe(house.id);
    expect(made.undo).toEqual({ kind: "create", taskId: made.taskId });
  });

  it("lists what was actually finished since a date", async () => {
    const made = await executeTool(userId, "create_task", JSON.stringify({ title: "File the quarterly taxes" }));
    await executeTool(userId, "complete_task", JSON.stringify({ taskId: made.taskId }));
    const since = new Date(Date.now() - 86_400_000).toISOString().slice(0, 10);
    const done = await executeTool(userId, "list_done", JSON.stringify({ since }));
    expect(done.ok).toBe(true);
    expect(JSON.stringify(done.tasks)).toMatch(/File the quarterly taxes/);
  });

  it("learns a corrected estimate and starts similar tasks from it", async () => {
    const made = await executeTool(userId, "create_task", JSON.stringify({ title: "Edit the podcast episode" }));
    const fixed = await executeTool(userId, "update_task", JSON.stringify({ taskId: made.taskId, estimateMinutes: 180 }));
    expect(fixed.summary).toMatch(/180 minutes/);
    const next = await executeTool(userId, "create_task", JSON.stringify({ title: "Edit the next podcast episode" }));
    const task = await prisma.task.findUniqueOrThrow({ where: { id: next.taskId! } });
    expect(task.estimateMinutes).toBe(180);
    expect(task.estimateConfidence).toBe("low");
    const told = await executeTool(userId, "create_task", JSON.stringify({ title: "Edit the bonus podcast episode", estimateMinutes: 20 }));
    const explicit = await prisma.task.findUniqueOrThrow({ where: { id: told.taskId! } });
    expect(explicit.estimateMinutes).toBe(20);
  });

  it("sets real preferences and saves the rest honestly", async () => {
    const hidden = await executeTool(userId, "set_preference", JSON.stringify({ setting: "hide_work", value: "on" }));
    expect(hidden.ok).toBe(true);
    const prefs = await prisma.userPreferences.findUniqueOrThrow({ where: { userId } });
    expect(prefs.hideWork).toBe(true);
    const wins = await executeTool(userId, "set_preference", JSON.stringify({ setting: "easy_win_minutes", value: "20" }));
    expect(wins.ok).toBe(true);
    expect((await prisma.userPreferences.findUniqueOrThrow({ where: { userId } })).winMinutes).toBe(15);
    const other = await executeTool(
      userId,
      "set_preference",
      JSON.stringify({ setting: "other", value: "Don't remind me about personal tasks during work meetings" }),
    );
    expect(other.summary).toMatch(/not|no setting/i);
    const memory = await prisma.personalMemory.findFirst({ where: { userId, kind: "preference" } });
    expect(memory?.text).toMatch(/work meetings/);
  });
});
