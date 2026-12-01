import { afterAll, describe, expect, it } from "vitest";
import request from "supertest";
import { createApp } from "../src/index.js";
import { prisma } from "../src/db/client.js";
import { signInWithGoogle } from "../src/lib/googleAccount.js";

const stamp = Date.now();
const freshEmail = `google-new-${stamp}@example.com`;
const linkedEmail = `google-link-${stamp}@example.com`;
const ids = [freshEmail, linkedEmail];

afterAll(async () => {
  await prisma.user.deleteMany({ where: { email: { in: ids } } });
  await prisma.$disconnect();
});

describe("Google account linking", () => {
  it("creates an account, then signs into that same account", async () => {
    const first = await signInWithGoogle({ sub: `sub-new-${stamp}`, email: freshEmail, name: "New Google" }, "America/New_York");
    const second = await signInWithGoogle({ sub: `sub-new-${stamp}`, email: freshEmail, name: "New Google" }, "UTC");
    expect(second.id).toBe(first.id);
    expect(second.passwordHash).toBeNull();
    expect(second.preferences?.timezone).toBe("America/New_York");
  });

  it("attaches Google to an existing email account and keeps the password", async () => {
    const passwordHash = "not-a-real-hash";
    const existing = await prisma.user.create({
      data: { email: linkedEmail, passwordHash, displayName: "Already Here" },
    });
    const linked = await signInWithGoogle({ sub: `sub-link-${stamp}`, email: linkedEmail, name: "Ignored" }, "UTC");
    expect(linked.id).toBe(existing.id);
    expect(linked.googleSub).toBe(`sub-link-${stamp}`);
    expect(linked.passwordHash).toBe(passwordHash);
    expect(linked.displayName).toBe("Already Here");
  });

  it("rejects a token the server cannot verify", async () => {
    process.env.GOOGLE_CLIENT_ID = process.env.GOOGLE_CLIENT_ID || "test-client";
    const res = await request(createApp()).post("/api/auth/google").send({ idToken: "not-a-token", timezone: "UTC" });
    expect(res.status).toBe(401);
  });
});
