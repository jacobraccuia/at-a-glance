import { describe, it, expect, beforeAll, afterAll, afterEach, vi } from "vitest";
import request from "supertest";
import { createApp } from "../src/index.js";
import { prisma } from "../src/db/client.js";

// Only accounts listed in FEEDBACK_BUILDERS may start a Claude build.
// Everyone else can still save Feedback as a suggestion.

const app = createApp();
const stamp = Date.now();
const builderEmail = `vitest-builder-${stamp}@example.com`;
const otherEmail = `vitest-other-${stamp}@example.com`;
const saved = { builders: process.env.FEEDBACK_BUILDERS, token: process.env.FEEDBACK_GITHUB_TOKEN };

async function signUp(email: string) {
  const agent = request.agent(app);
  const res = await agent
    .post("/api/auth/register")
    .send({ email, password: "password123", displayName: "Vitest", timezone: "UTC" });
  expect(res.status).toBe(201);
  return agent;
}

let builder: ReturnType<typeof request.agent>;
let other: ReturnType<typeof request.agent>;

beforeAll(async () => {
  builder = await signUp(builderEmail);
  other = await signUp(otherEmail);
  process.env.FEEDBACK_GITHUB_TOKEN = "test-token";
});

afterEach(() => {
  vi.unstubAllGlobals();
});

afterAll(async () => {
  process.env.FEEDBACK_BUILDERS = saved.builders;
  process.env.FEEDBACK_GITHUB_TOKEN = saved.token;
  await prisma.user.deleteMany({ where: { email: { in: [builderEmail, otherEmail] } } });
  await prisma.$disconnect();
});

describe("who can build Feedback", () => {
  it("keeps Feedback as a suggestion for an account that is not approved", async () => {
    process.env.FEEDBACK_BUILDERS = builderEmail.toUpperCase();
    const fetchSpy = vi.fn();
    vi.stubGlobal("fetch", fetchSpy);

    const item = await other.post("/api/feedback").send({ text: "make it purple" });
    expect(item.status).toBe(201);
    const started = await other.post(`/api/feedback/${item.body.id}/start`);
    expect(started.status).toBe(200);
    expect(started.body.status).toBe("stored");
    expect(started.body.detail).toMatch(/suggestion/i);
    expect(fetchSpy).not.toHaveBeenCalled();
  });

  it("lets nobody build when FEEDBACK_BUILDERS is empty", async () => {
    process.env.FEEDBACK_BUILDERS = "";
    const fetchSpy = vi.fn();
    vi.stubGlobal("fetch", fetchSpy);

    const item = await builder.post("/api/feedback").send({ text: "make it green" });
    const started = await builder.post(`/api/feedback/${item.body.id}/start`);
    expect(started.body.status).toBe("stored");
    expect(fetchSpy).not.toHaveBeenCalled();
  });

  it("starts a build for an approved account", async () => {
    process.env.FEEDBACK_BUILDERS = ` someone@example.com, ${builderEmail} `;
    const fetchSpy = vi.fn().mockResolvedValue(new Response(null, { status: 204 }));
    vi.stubGlobal("fetch", fetchSpy);

    const item = await builder.post("/api/feedback").send({ text: "make it blue" });
    const started = await builder.post(`/api/feedback/${item.body.id}/start`);
    expect(started.body.status).toBe("queued");
    await vi.waitFor(() => expect(fetchSpy).toHaveBeenCalled());
    expect(String(fetchSpy.mock.calls[0][0])).toContain("/actions/workflows/feedback-build.yml/dispatches");
  });
});
