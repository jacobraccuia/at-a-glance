import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const calls: Array<Record<string, unknown>> = [];
const replies: Array<{ id: string; outputText: string; calls: Array<{ callId: string; name: string; arguments: string }> }> = [];

vi.mock("../src/lib/assistant/live/openaiHttp.js", () => ({
  liveKey: () => "test-key",
  createResponse: vi.fn(async (body: Record<string, unknown>) => {
    calls.push(body);
    const next = replies.shift() ?? { id: `r${calls.length}`, outputText: "Okay.", calls: [] };
    return { ...next, inputTokens: 0, outputTokens: 0 };
  }),
}));

const { prisma } = await import("../src/db/client.js");
const { textTurn } = await import("../src/lib/assistant/live/sessions.js");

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
});
