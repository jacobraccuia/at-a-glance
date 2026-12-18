import { Prisma } from "@prisma/client";
import { prisma } from "../../db/client.js";
import { logTaskEvent } from "../taskEvents.js";
import type { PublishPreview } from "./policy.js";
import { defaultsForSource, placementFor } from "./taskDefaults.js";

export async function publishCandidateToTask(input: {
  userId: string;
  candidateId: string;
  sourceId: string;
  preview: PublishPreview;
  legacyExternalId?: string | null;
  actor: "user" | "system";
  reason: string;
}) {
  const candidate = await prisma.candidate.findFirst({
    where: { id: input.candidateId, userId: input.userId },
  });
  if (!candidate) return { ok: false as const, status: 404, error: "Not found" };
  if (candidate.reviewState === "published" && candidate.status === "open") {
    const link = await prisma.taskSourceLink.findFirst({
      where: { candidateId: candidate.id, userId: input.userId },
    });
    if (link) return { ok: true as const, taskId: link.taskId, created: false };
  }

  if (input.legacyExternalId) {
    const existing = await prisma.task.findFirst({
      where: { userId: input.userId, externalKey: input.legacyExternalId },
    });
    if (existing) {
      await prisma.taskSourceLink.upsert({
        where: { taskId_sourceId: { taskId: existing.id, sourceId: input.sourceId } },
        create: {
          userId: input.userId,
          taskId: existing.id,
          sourceId: input.sourceId,
          candidateId: candidate.id,
        },
        update: { candidateId: candidate.id },
      });
      await prisma.candidate.update({
        where: { id: candidate.id },
        data: {
          reviewState: "published",
          publicationOutcome: "publish",
          publishedTitle: input.preview.title,
          publishedNextStep: input.preview.nextStep,
          publishedContact: input.preview.contact,
          publishedDescription: input.preview.description,
          version: { increment: 1 },
        },
      });
      return { ok: true as const, taskId: existing.id, created: false };
    }
  }

  const placement = await placementFor(input.userId, await defaultsForSource(input.sourceId));
  const [source, prefs] = await Promise.all([
    prisma.sourceRecord.findUnique({
      where: { id: input.sourceId },
      select: { eligibleTitle: true, startedAt: true },
    }),
    prisma.userPreferences.findUnique({ where: { userId: input.userId }, select: { timezone: true } }),
  ]);
  const notes = composeTaskNotes({
    summary: input.preview.description,
    nextStep: input.preview.nextStep,
    contact: input.preview.contact,
    meetingTitle: source?.eligibleTitle ?? null,
    meetingStartedAt: source?.startedAt ?? null,
    timezone: prefs?.timezone ?? "UTC",
  });

  const task = await prisma.$transaction(async (tx) => {
    const created = await tx.task.create({
      data: {
        userId: input.userId,
        bucketId: placement.bucketId,
        hardDeadline: placement.hardDeadline,
        deadlineSource: placement.hardDeadline ? "inferred" : null,
        title: input.preview.title.slice(0, 500),
        notes,
        origin: "import",
        status: "active",
        externalKey: input.legacyExternalId ?? null,
      },
    });
    await logTaskEvent(tx, {
      taskId: created.id,
      userId: input.userId,
      type: "created",
      payload: { source: "integration-publish", candidateId: candidate.id },
    });
    await tx.taskSourceLink.create({
      data: {
        userId: input.userId,
        taskId: created.id,
        sourceId: input.sourceId,
        candidateId: candidate.id,
      },
    });
    await tx.candidate.update({
      where: { id: candidate.id },
      data: {
        reviewState: "published",
        publicationOutcome: "publish",
        publishedTitle: input.preview.title,
        publishedNextStep: input.preview.nextStep,
        publishedContact: input.preview.contact,
        publishedDescription: input.preview.description,
        version: { increment: 1 },
      },
    });
    await tx.publicationAudit.create({
      data: {
        userId: input.userId,
        candidateId: candidate.id,
        actor: input.actor,
        field: "publication",
        newValue: { title: input.preview.title, taskId: created.id },
        reason: input.reason,
      },
    });
    return created;
  });

  return { ok: true as const, taskId: task.id, created: true };
}

/**
 * Turn one line from a meeting (a maybe or a note) into a task, filed like a published follow-up,
 * then take that line off the meeting so it stops showing in Pending.
 */
export async function addMeetingLineAsTask(input: {
  userId: string;
  sourceId: string;
  kind: MeetingLineKind;
  text: string;
  title?: string;
}) {
  const source = await prisma.sourceRecord.findFirst({
    where: { id: input.sourceId, connection: { userId: input.userId } },
    select: { id: true, eligibleTitle: true, startedAt: true, meetingNotes: true, meetingMaybes: true },
  });
  if (!source) return { ok: false as const, status: 404, error: "Not found" };
  const field = input.kind === "maybe" ? "meetingMaybes" : "meetingNotes";
  const lines = stringList(source[field]);
  const text = input.text.trim();
  if (!lines.includes(text)) return { ok: false as const, status: 404, error: "That line is gone. Pull to refresh." };

  const title = (input.title?.trim() || text).replace(/[.\s]+$/, "").slice(0, 500);
  const [placement, prefs] = await Promise.all([
    defaultsForSource(input.sourceId).then((defaults) => placementFor(input.userId, defaults)),
    prisma.userPreferences.findUnique({ where: { userId: input.userId }, select: { timezone: true } }),
  ]);
  const notes = composeTaskNotes({
    // A note keeps its full sentence in the task when the title was shortened.
    summary: title === text ? null : text,
    meetingTitle: source.eligibleTitle,
    meetingStartedAt: source.startedAt,
    timezone: prefs?.timezone ?? "UTC",
  });

  const task = await prisma.$transaction(async (tx) => {
    const created = await tx.task.create({
      data: {
        userId: input.userId,
        bucketId: placement.bucketId,
        hardDeadline: placement.hardDeadline,
        deadlineSource: placement.hardDeadline ? "inferred" : null,
        title,
        notes,
        origin: "import",
        status: "active",
      },
    });
    await logTaskEvent(tx, {
      taskId: created.id,
      userId: input.userId,
      type: "created",
      payload: { source: "meeting-line", kind: input.kind },
    });
    await tx.taskSourceLink.upsert({
      where: { taskId_sourceId: { taskId: created.id, sourceId: source.id } },
      create: { userId: input.userId, taskId: created.id, sourceId: source.id },
      update: {},
    });
    await tx.sourceRecord.update({
      where: { id: source.id },
      data: { [field]: withoutLine(lines, text) },
    });
    return created;
  });
  return { ok: true as const, taskId: task.id };
}

/** Take one maybe or note off a meeting without making a task. */
export async function dismissMeetingLine(input: { userId: string; sourceId: string; kind: MeetingLineKind; text: string }) {
  const source = await prisma.sourceRecord.findFirst({
    where: { id: input.sourceId, connection: { userId: input.userId } },
    select: { id: true, meetingNotes: true, meetingMaybes: true },
  });
  if (!source) return false;
  const field = input.kind === "maybe" ? "meetingMaybes" : "meetingNotes";
  const lines = stringList(source[field]);
  await prisma.sourceRecord.update({
    where: { id: source.id },
    data: { [field]: withoutLine(lines, input.text.trim()) },
  });
  return true;
}

export type MeetingLineKind = "maybe" | "note";

export function stringList(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((line): line is string => typeof line === "string") : [];
}

function withoutLine(lines: string[], text: string) {
  const rest = lines.filter((line) => line !== text);
  return rest.length ? rest : Prisma.DbNull;
}

/**
 * The task's notes: a recap of the conversation first, then the next steps,
 * who it involves, and which meeting it came from.
 */
export function composeTaskNotes(input: {
  summary?: string | null;
  nextStep?: string | null;
  contact?: string | null;
  meetingTitle?: string | null;
  meetingStartedAt?: Date | null;
  timezone?: string;
}): string | null {
  const sections: string[] = [];
  const summary = input.summary?.trim();
  if (summary) sections.push(summary);

  const lines: string[] = [];
  const nextStep = input.nextStep?.trim();
  if (nextStep) lines.push(nextStep.includes("\n") ? `Next steps:\n${nextStep}` : `Next: ${nextStep}`);
  const contact = input.contact?.trim();
  if (contact) lines.push(`With: ${contact}`);
  const from = meetingLabel(input.meetingTitle, input.meetingStartedAt, input.timezone ?? "UTC");
  if (from) lines.push(`From: ${from}`);
  if (lines.length) sections.push(lines.join("\n"));

  return sections.join("\n\n").slice(0, 5000) || null;
}

function meetingLabel(title: string | null | undefined, startedAt: Date | null | undefined, timezone: string): string | null {
  const name = title?.trim() || null;
  let day: string | null = null;
  if (startedAt && !Number.isNaN(startedAt.getTime())) {
    try {
      day = startedAt.toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: timezone });
    } catch {
      day = startedAt.toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" });
    }
  }
  if (name && day) return `${name} (${day})`;
  return name ?? (day ? `Meeting on ${day}` : null);
}

export async function createNotice(input: {
  userId: string;
  connectionId?: string | null;
  kind: string;
  title: string;
  body?: string | null;
  dedupeKey: string;
}) {
  return prisma.integrationNotice.upsert({
    where: { userId_dedupeKey: { userId: input.userId, dedupeKey: input.dedupeKey } },
    create: {
      userId: input.userId,
      connectionId: input.connectionId ?? null,
      kind: input.kind,
      title: input.title.slice(0, 200),
      body: input.body?.slice(0, 500) ?? null,
      dedupeKey: input.dedupeKey,
    },
    update: {
      title: input.title.slice(0, 200),
      body: input.body?.slice(0, 500) ?? null,
      seenAt: null,
    },
  });
}
