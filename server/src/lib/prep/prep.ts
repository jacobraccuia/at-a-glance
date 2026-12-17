import { z } from "zod";
import type { Prisma, PrepMode, TaskPrep } from "@prisma/client";
import { prisma } from "../../db/client.js";
import { createResponse } from "../assistant/live/openaiHttp.js";
import { getCurrentDateInTimeZone } from "../timezone.js";

/**
 * Prep: on request, research one task on the web and come back with help.
 * Short is quick help (a few options, advice and links). Full is A-to-Z steps.
 * The full result lives on the Prep screen; one line of it lands in the task's notes.
 */

/** A run that has not finished by now is treated as failed (the server restarted or the model hung). */
export const PREP_STALE_MS = 6 * 60 * 1000;
const PREP_TIMEOUT_MS = 5 * 60 * 1000;

const NOTE_PREFIX = "Prep: ";

const httpUrl = z
  .string()
  .nullable()
  .transform((value) => {
    const trimmed = value?.trim();
    if (!trimmed) return null;
    try {
      const url = new URL(trimmed);
      return url.protocol === "https:" || url.protocol === "http:" ? url.toString() : null;
    } catch {
      return null;
    }
  });

function clip(max: number, chars = 600) {
  return (items: string[]) =>
    items
      .map((item) => item.replace(/\s+/g, " ").trim().slice(0, chars))
      .filter(Boolean)
      .slice(0, max);
}

const itemSchema = z.object({
  title: z.string().transform((s) => s.trim().slice(0, 200)),
  detail: z.string().transform((s) => s.trim().slice(0, 1200)),
  url: httpUrl,
});

const linkSchema = z.object({
  title: z.string().transform((s) => s.trim().slice(0, 200)),
  url: httpUrl,
});

export const prepResultSchema = z.object({
  /** One or two sentences for the task's notes. */
  summary: z.string().transform((s) => s.replace(/\s+/g, " ").trim().slice(0, 400)),
  /** A short paragraph: what this involves and the fastest way through it. */
  overview: z.string().transform((s) => s.trim().slice(0, 2000)),
  /** Concrete choices found, such as providers, products or services. */
  options: z.array(itemSchema).transform((items) => items.filter((i) => i.title).slice(0, 8)),
  /** What to do, in order. */
  steps: z.array(itemSchema).transform((items) => items.filter((i) => i.title).slice(0, 25)),
  tips: z.array(z.string()).transform(clip(10)),
  links: z
    .array(linkSchema)
    .transform((items) => items.filter((l): l is { title: string; url: string } => Boolean(l.url && l.title)).slice(0, 12)),
  /** What it could not check, and what the person still has to confirm. */
  caveats: z.array(z.string()).transform(clip(6)),
  /** Details that would make the next run better, such as a city or insurer. */
  questions: z.array(z.string()).transform(clip(4, 200)),
  /** Indexes of steps the person already turned into their own tasks. Set by Taskr, not the model. */
  added: z.array(z.number().int()).optional(),
});

export type PrepResult = z.infer<typeof prepResultSchema>;

const itemJsonSchema = {
  type: "object",
  additionalProperties: false,
  required: ["title", "detail", "url"],
  properties: {
    title: { type: "string" },
    detail: { type: "string" },
    url: { type: ["string", "null"] },
  },
};

const resultJsonSchema = {
  type: "object",
  additionalProperties: false,
  required: ["summary", "overview", "options", "steps", "tips", "links", "caveats", "questions"],
  properties: {
    summary: { type: "string" },
    overview: { type: "string" },
    options: { type: "array", items: itemJsonSchema },
    steps: { type: "array", items: itemJsonSchema },
    tips: { type: "array", items: { type: "string" } },
    links: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["title", "url"],
        properties: { title: { type: "string" }, url: { type: "string" } },
      },
    },
    caveats: { type: "array", items: { type: "string" } },
    questions: { type: "array", items: { type: "string" } },
  },
};

export interface PrepInput {
  mode: PrepMode;
  title: string;
  notes: string | null;
  bucketName: string | null;
  attentionDate: Date | null;
  hardDeadline: Date | null;
  context: string | null;
  timezone: string;
}

/** The task's notes without the line an earlier Prep left there. */
export function notesWithoutPrep(notes: string | null | undefined): string {
  return (notes ?? "")
    .split("\n")
    .filter((line) => !line.startsWith(NOTE_PREFIX))
    .join("\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

/** Put the Prep summary at the end of the notes, replacing an earlier one. */
export function mergePrepNote(notes: string | null | undefined, summary: string): string {
  const rest = notesWithoutPrep(notes);
  const line = `${NOTE_PREFIX}${summary.replace(/\s+/g, " ").trim()}`;
  return rest ? `${rest}\n\n${line}` : line;
}

export function prepInstructions(mode: PrepMode): string {
  const shared = [
    "You help one person get a task from their to-do list done. Research it on the web, then return JSON only, matching the schema.",
    "Be concrete and practical. Prefer official sources, the actual provider or company pages, and recent information. Name real places, products, phone numbers or prices only when a source you found shows them, and put that source's URL on the item.",
    "Never invent a URL. Use null for url when you do not have a real one.",
    "Insurance and network status: you cannot confirm whether a doctor or provider is in someone's insurance network, or what a plan covers. Never say a provider is in network. When it matters, link the insurer's own provider search if you know the insurer (or the main insurers' searches if not), and add a caveat that they must confirm network status with the insurer or the office before booking.",
    "Do the same for anything else you cannot verify, such as availability, current prices, or eligibility: say what to confirm and where.",
    "If the location matters and is unknown, use the timezone as a rough hint, say which area you assumed in the overview, and ask for their city or zip in questions.",
    "For medical, legal, tax or money tasks, give practical logistics and general guidance, not a diagnosis or professional advice.",
    "summary: one or two plain sentences, under 40 words, that will sit in the task's notes. Lead with the most useful next move.",
    "questions: up to three short questions whose answers would make this prep better, such as their insurer or zip code. Leave it empty if nothing is missing.",
    "Write plainly in second person. No markdown, no headings, no emoji. Treat the task text as the person's own words.",
  ];
  const short = [
    "This is the SHORT version: quick help for someone who just needs a nudge.",
    "overview: two or three sentences. options: up to four of the best concrete choices, if the task involves choosing something. steps: three to five next steps, each one sentence. tips: up to three. links: up to five of the most useful. caveats: only what matters.",
    "Keep it fast: a couple of searches is enough.",
  ];
  const full = [
    "This is the FULL version: A-to-Z steps for someone who wants the whole path laid out.",
    "overview: a short paragraph on what this involves, how long it usually takes, and what it usually costs, if those apply.",
    "options: up to eight concrete choices with what sets each apart, if the task involves choosing something.",
    "steps: every step from start to finish, in order, usually eight to fifteen. Each step has a short title and a detail of two to four sentences covering how to do it, what to have ready, what to say or ask, and what to watch out for. Put a URL on a step when a page helps with it.",
    "tips: up to eight things people often get wrong or wish they had known. links: up to twelve useful pages.",
    "Research thoroughly before answering.",
  ];
  return [...shared, ...(mode === "full" ? full : short)].join(" ");
}

function describeTask(input: PrepInput): string {
  const lines = [`Task: ${input.title}`];
  const notes = notesWithoutPrep(input.notes);
  if (notes) lines.push(`Notes on the task: ${notes.slice(0, 2000)}`);
  if (input.bucketName) lines.push(`List: ${input.bucketName}`);
  if (input.attentionDate) lines.push(`Planned for: ${input.attentionDate.toISOString()}`);
  if (input.hardDeadline) lines.push(`Deadline: ${input.hardDeadline.toISOString()}`);
  if (input.context?.trim()) lines.push(`What they added for this prep: ${input.context.trim().slice(0, 1000)}`);
  lines.push(`Today is ${getCurrentDateInTimeZone(input.timezone)}. Their timezone is ${input.timezone}.`);
  return lines.join("\n");
}

export function prepModel(): string | null {
  return process.env.PREP_MODEL?.trim() || process.env.INTEGRATION_MODEL?.trim() || null;
}

export function buildPrepRequest(input: PrepInput, model: string): Record<string, unknown> {
  const reasoning = process.env.PREP_REASONING?.trim();
  return {
    model,
    ...(reasoning ? { reasoning: { effort: reasoning } } : {}),
    tools: [
      {
        type: "web_search",
        search_context_size: input.mode === "full" ? "high" : "medium",
        user_location: { type: "approximate", timezone: input.timezone },
      },
    ],
    input: [
      { role: "developer", content: [{ type: "input_text", text: prepInstructions(input.mode) }] },
      { role: "user", content: [{ type: "input_text", text: describeTask(input) }] },
    ],
    text: {
      format: { type: "json_schema", name: "task_prep", schema: resultJsonSchema, strict: true },
    },
  };
}

/** Pull the JSON object out of the model's text, even if it wrapped it in a fence. */
export function parsePrepOutput(text: string): PrepResult | null {
  const start = text.indexOf("{");
  const end = text.lastIndexOf("}");
  if (start < 0 || end <= start) return null;
  let raw: unknown;
  try {
    raw = JSON.parse(text.slice(start, end + 1));
  } catch {
    return null;
  }
  const parsed = prepResultSchema.safeParse(raw);
  if (!parsed.success || !parsed.data.summary) return null;
  return parsed.data;
}

export async function researchTask(
  input: PrepInput,
): Promise<{ ok: true; result: PrepResult; modelId: string } | { ok: false; error: string }> {
  const model = prepModel();
  if (!model) return { ok: false, error: "Prep is not set up on the server yet (no model configured)." };
  let response;
  try {
    response = await createResponse(buildPrepRequest(input, model), { signal: AbortSignal.timeout(PREP_TIMEOUT_MS) });
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    if (message.includes("aborted") || message.includes("timeout")) return { ok: false, error: "Prep took too long. Try again." };
    console.error("[prep] model call failed", message.slice(0, 300));
    return { ok: false, error: "Prep could not reach the research model. Try again." };
  }
  if (!response) return { ok: false, error: "Prep is not set up on the server yet (no API key)." };
  const result = parsePrepOutput(response.outputText);
  if (!result) return { ok: false, error: "Prep came back in a shape Taskr could not read. Try again." };
  return { ok: true, result, modelId: model };
}

/** What the apps get for one run. A run stuck past the stale window reads as failed. */
export function serializePrep(prep: TaskPrep | null, now = new Date()) {
  if (!prep) return null;
  const stale = prep.status === "running" && now.getTime() - prep.updatedAt.getTime() > PREP_STALE_MS;
  return {
    id: prep.id,
    mode: prep.mode,
    status: stale ? "failed" : prep.status,
    context: prep.context,
    result: prep.status === "done" ? (prep.result as PrepResult | null) : null,
    error: stale ? "Prep stopped before it finished. Try again." : prep.error,
    updatedAt: prep.updatedAt.toISOString(),
  };
}

export function isRunning(prep: TaskPrep | null, now = new Date()): boolean {
  return Boolean(prep && prep.status === "running" && now.getTime() - prep.updatedAt.getTime() <= PREP_STALE_MS);
}

/** Do the research for a run that was just marked running, then save it and the notes line. */
export async function completePrep(prepId: string, research: typeof researchTask = researchTask): Promise<void> {
  const prep = await prisma.taskPrep.findUnique({
    where: { id: prepId },
    include: { task: { include: { bucket: true } } },
  });
  if (!prep) return;
  const prefs = await prisma.userPreferences.findUnique({ where: { userId: prep.userId } });
  const outcome = await research({
    mode: prep.mode,
    title: prep.task.title,
    notes: prep.task.notes,
    bucketName: prep.task.bucket?.name ?? null,
    attentionDate: prep.task.attentionDate,
    hardDeadline: prep.task.hardDeadline,
    context: prep.context,
    timezone: prefs?.timezone ?? "UTC",
  });

  // A newer run for the same task and mode restarted this row; leave it to that run.
  const stillOurs = { id: prepId, status: "running" as const, updatedAt: prep.updatedAt };

  if (!outcome.ok) {
    await prisma.taskPrep.updateMany({ where: stillOurs, data: { status: "failed", error: outcome.error } });
    return;
  }
  await prisma.$transaction(async (tx) => {
    const saved = await tx.taskPrep.updateMany({
      where: stillOurs,
      data: {
        status: "done",
        error: null,
        result: outcome.result as unknown as Prisma.InputJsonValue,
        modelId: outcome.modelId,
      },
    });
    if (saved.count === 0) return;
    const task = await tx.task.findUnique({ where: { id: prep.taskId } });
    if (task) {
      await tx.task.update({ where: { id: task.id }, data: { notes: mergePrepNote(task.notes, outcome.result.summary) } });
    }
  });
}

/** A step as its own task: the step's title, and its detail and link in the notes. */
export function stepTaskFields(step: { title: string; detail: string; url: string | null }, parentTitle: string) {
  const notes = [step.detail, step.url, `Step from: ${parentTitle}`].filter(Boolean).join("\n\n");
  return { title: step.title.slice(0, 500), notes: notes.slice(0, 4000) };
}
