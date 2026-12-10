import { prisma } from "../../db/client.js";

export async function identityNamesFor(userId: string): Promise<string[]> {
  const [maps, user] = await Promise.all([
    prisma.identityMapping.findMany({ where: { userId, verified: true } }),
    prisma.user.findUnique({ where: { id: userId }, select: { displayName: true } }),
  ]);
  const names = new Set<string>();
  for (const map of maps) {
    if (map.displayName.trim()) names.add(map.displayName.trim());
    for (const alias of map.aliases) {
      if (alias.trim()) names.add(alias.trim());
    }
  }
  if (user?.displayName?.trim()) names.add(user.displayName.trim());
  return [...names];
}
