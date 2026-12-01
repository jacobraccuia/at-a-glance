import { OAuth2Client } from "google-auth-library";
import { prisma } from "../db/client.js";
import { ensureDefaultBucket } from "./defaultBucket.js";

export class GoogleAuthError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

export type GoogleProfile = { sub: string; email: string; name: string };

const google = new OAuth2Client();

const nativeAudiences = [
  "856078218533-rs6q4rhbvnbc1llb3tmcllhphe48dbaf.apps.googleusercontent.com",
  "856078218533-31h8lur4e5hljke5hmuovcls6pr14j0m.apps.googleusercontent.com",
  "856078218533-63m6a2ls55r9o208oea7ctked8tideer.apps.googleusercontent.com",
];

/** Confirms the token was issued for a Taskr Google client and the email is verified. */
export async function verifyGoogleIdToken(idToken: string): Promise<GoogleProfile> {
  const audience = [...new Set([process.env.GOOGLE_CLIENT_ID, ...nativeAudiences].filter((id): id is string => Boolean(id)))];
  let payload;
  try {
    const ticket = await google.verifyIdToken({ idToken, audience });
    payload = ticket.getPayload();
  } catch {
    throw new GoogleAuthError(401, "Google sign-in failed");
  }
  const email = payload?.email?.trim().toLowerCase();
  if (!payload?.sub || !email || payload.email_verified !== true) {
    throw new GoogleAuthError(401, "Google did not share a verified email");
  }
  const name = payload.name?.trim() || email;
  return { sub: payload.sub, email, name: name.slice(0, 100) };
}

/** Same person keeps the same tasks. A new Gmail address gets a new account. */
export async function signInWithGoogle(profile: GoogleProfile, timezone: string) {
  const bySub = await prisma.user.findUnique({
    where: { googleSub: profile.sub },
    include: { preferences: true },
  });
  if (bySub) return bySub;

  const byEmail = await prisma.user.findFirst({
    where: { email: { equals: profile.email, mode: "insensitive" } },
    include: { preferences: true },
  });
  if (byEmail) {
    if (byEmail.googleSub && byEmail.googleSub !== profile.sub) {
      throw new GoogleAuthError(409, "That email is already linked to a different Google account");
    }
    return prisma.user.update({
      where: { id: byEmail.id },
      data: { googleSub: profile.sub },
      include: { preferences: true },
    });
  }

  const user = await prisma.user.create({
    data: {
      email: profile.email,
      googleSub: profile.sub,
      displayName: profile.name,
      preferences: { create: { timezone: timezone || "UTC" } },
    },
    include: { preferences: true },
  });
  await ensureDefaultBucket(user.id);
  return user;
}
