import { Router } from "express";
import bcrypt from "bcrypt";
import { z } from "zod";
import { prisma } from "../db/client.js";
import { createGuestUser, publicUser } from "../lib/guest.js";
import { ensureDefaultBucket } from "../lib/defaultBucket.js";
import { GoogleAuthError, signInWithGoogle, verifyGoogleIdToken } from "../lib/googleAccount.js";

// auto is the moving sky (always dark). auto-* are its other styles. The rest stay put.
const looks = ["auto", "auto-light", "auto-daynight", "auto-system", "night", "clear", "warm", "dusk"] as const;
const homes = ["all", "today"] as const;

type Prefs = {
  timezone: string;
  personalityId: string;
  assistantFocus: string;
  look: string;
  home: string;
  hideWork: boolean;
  hideFinished: boolean;
  winMinutes: number;
  boardSet: boolean;
};

function authBody(
  user: { id: string; email: string; displayName: string },
  prefs: Prefs | null,
) {
  const focus =
    prefs?.assistantFocus === "chat" || prefs?.assistantFocus === "task" || prefs?.assistantFocus === "both"
      ? prefs.assistantFocus
      : "both";
  const win = prefs?.winMinutes;
  return {
    ...publicUser(user, prefs?.timezone ?? "UTC"),
    personalityId: prefs?.personalityId ?? "puck",
    assistantFocus: focus,
    look: looks.includes(prefs?.look as (typeof looks)[number]) ? prefs!.look : "auto",
    home: homes.includes(prefs?.home as (typeof homes)[number]) ? prefs!.home : "all",
    hideWork: prefs?.hideWork ?? false,
    hideFinished: prefs?.hideFinished ?? false,
    winMinutes: win === 15 || win === 45 || win === 30 ? win : 30,
    boardSet: prefs?.boardSet ?? false,
  };
}

async function authBodyFor(userId: string) {
  const user = await prisma.user.findUnique({
    where: { id: userId },
    include: { preferences: true },
  });
  if (!user) return null;
  return authBody(user, user.preferences);
}

export const authRouter = Router();

const registerSchema = z.object({
  email: z.string().email(),
  password: z.string().min(8),
  displayName: z.string().min(1).max(100),
  timezone: z.string().min(1).max(100).default("UTC"),
});

authRouter.post("/register", async (req, res) => {
  const parsed = registerSchema.safeParse(req.body);
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }
  const { email, password, displayName, timezone } = parsed.data;

  const existing = await prisma.user.findUnique({ where: { email } });
  if (existing) {
    return res.status(409).json({ error: "Email already registered" });
  }

  const passwordHash = await bcrypt.hash(password, 12);
  const user = await prisma.user.create({
    data: {
      email,
      passwordHash,
      displayName,
      preferences: { create: { timezone } },
    },
  });

  req.session.userId = user.id;
  await ensureDefaultBucket(user.id);
  const body = await authBodyFor(user.id);
  return res.status(201).json(body);
});

const loginSchema = z.object({
  email: z.string().email(),
  password: z.string().min(1),
});

authRouter.post("/login", async (req, res) => {
  const parsed = loginSchema.safeParse(req.body);
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }
  const { email, password } = parsed.data;

  const user = await prisma.user.findUnique({
    where: { email },
    include: { preferences: true },
  });
  if (!user?.passwordHash) {
    return res.status(401).json({ error: "Invalid credentials" });
  }
  const valid = await bcrypt.compare(password, user.passwordHash);
  if (!valid) {
    return res.status(401).json({ error: "Invalid credentials" });
  }

  req.session.userId = user.id;
  return res.json(await authBodyFor(user.id));
});

const guestSchema = z.object({
  timezone: z.string().min(1).max(100).default("UTC"),
});

/** One-tap throwaway account for phone / feature testing. */
authRouter.post("/guest", async (req, res) => {
  const parsed = guestSchema.safeParse(req.body ?? {});
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }
  const user = await createGuestUser(parsed.data.timezone);
  req.session.userId = user.id;
  return res.status(201).json(await authBodyFor(user.id));
});

const googleSchema = z.object({
  idToken: z.string().min(1),
  timezone: z.string().min(1).max(100).default("UTC"),
});

authRouter.post("/google", async (req, res) => {
  const parsed = googleSchema.safeParse(req.body ?? {});
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }
  try {
    const profile = await verifyGoogleIdToken(parsed.data.idToken);
    const user = await signInWithGoogle(profile, parsed.data.timezone);
    req.session.userId = user.id;
    return res.json(await authBodyFor(user.id));
  } catch (err) {
    if (err instanceof GoogleAuthError) {
      return res.status(err.status).json({ error: err.message });
    }
    return res.status(401).json({ error: "Google sign-in failed" });
  }
});

authRouter.post("/logout", (req, res) => {
  req.session.destroy(() => {
    res.status(204).send();
  });
});

authRouter.get("/me", async (req, res) => {
  if (!req.session.userId) {
    return res.status(401).json({ error: "Not authenticated" });
  }
  const user = await prisma.user.findUnique({
    where: { id: req.session.userId },
    include: { preferences: true },
  });
  if (!user) {
    return res.status(401).json({ error: "Not authenticated" });
  }
  return res.json(authBody(user, user.preferences));
});

const boardSchema = z.object({
  look: z.enum(looks),
  home: z.enum(homes),
  hideWork: z.boolean(),
  hideFinished: z.boolean(),
  winMinutes: z.union([z.literal(15), z.literal(30), z.literal(45)]),
  boardSet: z.literal(true),
});

authRouter.patch("/preferences", async (req, res) => {
  if (!req.session.userId) {
    return res.status(401).json({ error: "Not authenticated" });
  }
  const parsed = boardSchema.safeParse(req.body ?? {});
  if (!parsed.success) {
    return res.status(400).json({ error: parsed.error.flatten() });
  }
  const userId = req.session.userId;
  const data = parsed.data;
  await prisma.userPreferences.upsert({
    where: { userId },
    update: data,
    create: { userId, ...data },
  });
  return res.json(await authBodyFor(userId));
});
