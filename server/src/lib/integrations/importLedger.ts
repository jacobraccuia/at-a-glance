import { readFile, writeFile, mkdir } from "node:fs/promises";
import path from "node:path";
import { prisma } from "../../db/client.js";

export interface LedgerImportInput {
  userId: string;
  ledgerPath: string;
  ackPath: string;
  dryRun: boolean;
  backupDir?: string;
}

export interface LedgerImportReport {
  dryRun: boolean;
  taskCounts: Record<string, number>;
  ackCount: number;
  linkedExisting: string[];
  ackedMissingTask: string[];
  cleanupNeeded: Array<{ externalId: string; ledgerGroup: string; taskId: string | null }>;
  importedCandidates: number;
  coverageMeetings: number;
  issues: string[];
}

export async function importLedger(input: LedgerImportInput): Promise<LedgerImportReport> {
  const ledgerRaw = JSON.parse(await readFile(input.ledgerPath, "utf8")) as Record<string, unknown>;
  const ackRaw = JSON.parse(await readFile(input.ackPath, "utf8")) as { acked?: unknown };
  const tasks = Array.isArray(ledgerRaw.tasks) ? (ledgerRaw.tasks as Array<Record<string, unknown>>) : [];
  const acked = new Set(
    Array.isArray(ackRaw.acked) ? ackRaw.acked.filter((x): x is string => typeof x === "string") : []
  );
  const scan = (ledgerRaw.scan as { meetings?: unknown }) ?? {};
  const meetings = Array.isArray(scan.meetings) ? (scan.meetings as Array<Record<string, unknown>>) : [];

  const taskCounts: Record<string, number> = {};
  for (const task of tasks) {
    const key = `${String(task.group)}/${String(task.status)}`;
    taskCounts[key] = (taskCounts[key] ?? 0) + 1;
  }

  const report: LedgerImportReport = {
    dryRun: input.dryRun,
    taskCounts,
    ackCount: acked.size,
    linkedExisting: [],
    ackedMissingTask: [],
    cleanupNeeded: [],
    importedCandidates: 0,
    coverageMeetings: meetings.length,
    issues: [],
  };

  if (!input.dryRun && input.backupDir) {
    await mkdir(input.backupDir, { recursive: true });
    const stamp = new Date().toISOString().replace(/[:.]/g, "-");
    await writeFile(path.join(input.backupDir, `ledger-${stamp}.json`), JSON.stringify(ledgerRaw, null, 2));
    await writeFile(path.join(input.backupDir, `ack-${stamp}.json`), JSON.stringify(ackRaw, null, 2));
  }

  // Ensure a synthetic connection/source bucket for legacy evidence.
  let connectionId: string | null = null;
  if (!input.dryRun) {
    const existing = await prisma.integrationConnection.findFirst({
      where: { userId: input.userId, provider: "legacy-ledger" },
    });
    const connection =
      existing ??
      (await prisma.integrationConnection.create({
        data: {
          userId: input.userId,
          provider: "legacy-ledger",
          mode: "off",
          enabled: false,
          processingEnabled: false,
        },
      }));
    connectionId = connection.id;
  }

  for (const id of acked) {
    const task = await prisma.task.findFirst({ where: { userId: input.userId, externalKey: id } });
    const ledger = tasks.find((t) => t.id === id);
    if (!task) report.ackedMissingTask.push(id);
    else report.linkedExisting.push(id);
    if (ledger && ledger.group !== "my_actions") {
      report.cleanupNeeded.push({
        externalId: id,
        ledgerGroup: String(ledger.group),
        taskId: task?.id ?? null,
      });
    }
  }

  if (input.dryRun) {
    await prisma.ledgerImport.create({
      data: { userId: input.userId, dryRun: true, report: report as object },
    });
    return report;
  }

  if (!connectionId) {
    report.issues.push("missing connection");
    return report;
  }

  for (const meeting of meetings) {
    const providerObjectId = String(meeting.meeting_id ?? "");
    if (!providerObjectId) continue;
    const review = String(meeting.review_status ?? "");
    await prisma.sourceRecord.upsert({
      where: {
        connectionId_providerObjectId: { connectionId, providerObjectId },
      },
      create: {
        connectionId,
        providerObjectId,
        processingState: review === "excluded_non_work" ? "excluded" : review === "reviewed" ? "processed" : "queued",
        exclusionState: review === "excluded_non_work" ? "excluded_non_work" : null,
        coverage: review === "reviewed" ? "full" : "none",
        startedAt: typeof meeting.date === "string" ? new Date(meeting.date) : null,
        eligibleTitle: review === "excluded_non_work" ? null : typeof meeting.title === "string" ? meeting.title : null,
      },
      update: {
        processingState: review === "excluded_non_work" ? "excluded" : review === "reviewed" ? "processed" : "queued",
        exclusionState: review === "excluded_non_work" ? "excluded_non_work" : null,
      },
    });
  }

  for (const item of tasks) {
    const externalId = typeof item.id === "string" ? item.id : null;
    if (!externalId) continue;
    const group = String(item.group ?? "needs_review");
    const status = String(item.status ?? "open");
    const existingTask = await prisma.task.findFirst({
      where: { userId: input.userId, externalKey: externalId },
    });
    if (existingTask) {
      // Link only. Do not copy ledger evidence into task notes.
      report.linkedExisting.push(externalId);
    }
    if (acked.has(externalId) && !existingTask) {
      // Preserve acknowledgment without recreating a task.
      report.ackedMissingTask.push(externalId);
    }

    const sourceId = await ensureLegacySource(connectionId, item);
    const known = new Set([
      "id",
      "title",
      "group",
      "status",
      "owner",
      "personal_owner",
      "ownership_confidence",
      "ownership_note",
      "collaborators",
      "priority",
      "priority_basis",
      "due_date",
      "due_text",
      "next_step",
      "dependencies",
      "sources",
      "user_notes",
      "scope_note",
      "planning_notes",
      "discovered_at",
      "date_conflict",
      "related_meetings",
      "ownership_audit_previous",
    ]);
    const legacyPayload: Record<string, unknown> = {};
    for (const [key, value] of Object.entries(item)) {
      if (!known.has(key)) legacyPayload[key] = value;
    }

    await prisma.candidate.upsert({
      where: { userId_legacyExternalId: { userId: input.userId, legacyExternalId: externalId } },
      create: {
        userId: input.userId,
        sourceId,
        legacyExternalId: externalId,
        group: toGroup(group),
        status: toStatus(status),
        title: String(item.title ?? externalId).slice(0, 500),
        nextStep: typeof item.next_step === "string" ? item.next_step : null,
        ownerName: typeof item.owner === "string" ? item.owner : null,
        personalOwner: typeof item.personal_owner === "string" ? item.personal_owner : null,
        ownershipConfidence: typeof item.ownership_confidence === "string" ? item.ownership_confidence : null,
        ownershipNote: typeof item.ownership_note === "string" ? item.ownership_note : null,
        collaborators: item.collaborators ?? undefined,
        priority: typeof item.priority === "string" ? item.priority : null,
        priorityBasis: typeof item.priority_basis === "string" ? item.priority_basis : null,
        dueText: typeof item.due_text === "string" ? item.due_text : null,
        dueDate: typeof item.due_date === "string" && item.due_date ? new Date(item.due_date) : null,
        userNotes: typeof item.user_notes === "string" ? item.user_notes : null,
        dependencies: item.dependencies ?? undefined,
        evidence: { sources: item.sources ?? [], restricted: true } as object,
        legacyPayload: legacyPayload as object,
        publicationOutcome: group === "my_actions" && status === "open" ? "review" : "keep_restricted",
        reviewState: acked.has(externalId) ? "acked_legacy" : "imported",
        publishedTitle: null,
        publishedNextStep: null,
        publishedContact: null,
        publishedDescription: null,
      },
      update: {
        legacyPayload: legacyPayload as object,
        evidence: { sources: item.sources ?? [], restricted: true } as object,
      },
    });

    if (existingTask) {
      await prisma.taskSourceLink.upsert({
        where: { taskId_sourceId: { taskId: existingTask.id, sourceId } },
        create: {
          userId: input.userId,
          taskId: existingTask.id,
          sourceId,
        },
        update: {},
      });
    }

    report.importedCandidates += 1;
  }

  await prisma.ledgerImport.create({
    data: { userId: input.userId, dryRun: false, report: report as object },
  });
  return report;
}

async function ensureLegacySource(connectionId: string, item: Record<string, unknown>) {
  const sources = Array.isArray(item.sources) ? (item.sources as Array<Record<string, unknown>>) : [];
  const meetingId = typeof sources[0]?.meeting_id === "string" ? sources[0].meeting_id : `legacy:${String(item.id)}`;
  const row = await prisma.sourceRecord.upsert({
    where: { connectionId_providerObjectId: { connectionId, providerObjectId: meetingId } },
    create: {
      connectionId,
      providerObjectId: meetingId,
      processingState: "processed",
      coverage: "full",
    },
    update: {},
  });
  return row.id;
}

function toGroup(value: string) {
  if (value === "my_actions" || value === "waiting" || value === "needs_review" || value === "completed") return value;
  return "needs_review" as const;
}

function toStatus(value: string) {
  if (value === "open" || value === "done" || value === "dismissed") return value;
  return "open" as const;
}
