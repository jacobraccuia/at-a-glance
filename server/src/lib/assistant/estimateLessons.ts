import { prisma } from "../../db/client.js";
import { phraseFromTitle } from "./bucketLessons.js";

/**
 * Estimates the user set or corrected, keyed by the words of the task title.
 * Applied only to a new task about the same thing, and only when no estimate
 * was given. Explicit estimates always win.
 */
export async function rememberEstimate(userId: string, title: string, minutes: number, previous: number | null) {
  const phrase = phraseFromTitle(title);
  if (!phrase || !(minutes > 0)) return;
  await prisma.estimateLesson.upsert({
    where: { userId_phrase: { userId, phrase } },
    create: { userId, phrase, minutes, previous },
    update: { minutes, previous },
  });
}

/** The longest remembered phrase whose words all appear in the title. */
export async function learnedEstimate(userId: string, title: string): Promise<number | null> {
  const phrase = phraseFromTitle(title);
  if (!phrase) return null;
  const words = new Set(phrase.split(" "));
  const rows = await prisma.estimateLesson.findMany({ where: { userId }, orderBy: { updatedAt: "desc" }, take: 60 });
  const ranked = rows.sort((a, b) => b.phrase.split(" ").length - a.phrase.split(" ").length);
  for (const row of ranked) {
    const lessonWords = row.phrase.split(" ").filter(Boolean);
    if (lessonWords.length > 0 && lessonWords.every((word) => words.has(word))) return row.minutes;
  }
  return null;
}
