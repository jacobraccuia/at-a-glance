import { prisma } from "../../db/client.js";

export async function connectionForUser(userId: string, connectionId: string) {
  return prisma.integrationConnection.findFirst({
    where: {
      id: connectionId,
      OR: [
        { userId },
        { organization: { members: { some: { userId } } } },
      ],
    },
    include: { policies: true, organization: { include: { members: true, policies: true } } },
  });
}

export async function requireConnectionOwnerOrAdmin(userId: string, connectionId: string) {
  const connection = await connectionForUser(userId, connectionId);
  if (!connection) return null;
  if (connection.userId === userId) return connection;
  const membership = connection.organization?.members.find((m) => m.userId === userId);
  if (membership?.role === "admin") return connection;
  return null;
}

export async function canReadEvidence(userId: string, sourceId: string): Promise<boolean> {
  const source = await prisma.sourceRecord.findFirst({
    where: { id: sourceId },
    include: {
      connection: {
        include: { organization: { include: { members: true } } },
      },
    },
  });
  if (!source) return false;
  if (source.exclusionState) return false;
  if (source.connection.userId === userId) return true;
  return Boolean(source.connection.organization?.members.some((m) => m.userId === userId));
}

export async function candidateForUser(userId: string, candidateId: string) {
  return prisma.candidate.findFirst({ where: { id: candidateId, userId } });
}

export function publishedFieldsOnly<T extends { title: string; notes?: string | null }>(task: T): {
  title: string;
  notes: string | null;
} {
  return { title: task.title, notes: task.notes ?? null };
}
