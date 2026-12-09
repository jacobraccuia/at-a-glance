import { prisma } from "../db/client.js";
import { ensureFeatureBucket } from "./features/requests.js";

export const DEFAULT_BUCKET_NAME = "Main";
const DEFAULT_BUCKET_COLOR = "#8A8175";
export const WORK_BUCKET_NAME = "Work";
const WORK_BUCKET_COLOR = "#3D6B8C";

/** Meeting follow-ups live here. Created once per user. */
export async function ensureWorkBucket(userId: string) {
  const open = await prisma.bucket.findMany({
    where: { userId, archivedAt: null },
    orderBy: { createdAt: "asc" },
  });
  const existing = open.find((bucket) => bucket.name.trim().toLowerCase() === "work");
  if (existing) return existing;
  const maxSort = await prisma.bucket.aggregate({
    where: { userId },
    _max: { sortOrder: true },
  });
  return prisma.bucket.create({
    data: {
      userId,
      name: WORK_BUCKET_NAME,
      color: WORK_BUCKET_COLOR,
      sortOrder: (maxSort._max.sortOrder ?? -1) + 1,
    },
  });
}

/** The home bucket. Created once per user. Rename later; do not archive. */
export async function ensureDefaultBucket(userId: string) {
  const existing = await prisma.bucket.findFirst({ where: { userId, isDefault: true } });
  if (existing) {
    await ensureFeatureBucket(userId);
    return existing;
  }
  const created = await prisma.bucket.create({
    data: {
      userId,
      name: DEFAULT_BUCKET_NAME,
      color: DEFAULT_BUCKET_COLOR,
      sortOrder: -1,
      isDefault: true,
    },
  });
  await ensureFeatureBucket(userId);
  return created;
}
