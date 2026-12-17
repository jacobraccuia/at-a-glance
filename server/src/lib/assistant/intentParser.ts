// Phase 2, core slice: turns free-form quick-capture text into structured,
// *suggested* task fields (bucket, importance, estimate, rough date).
//
// Design principles (see CURSOR_MASTER_PROMPT.md "Universal conversational
// assistant" + "Prioritization"):
// - Deterministic command execution stays separate from LLM parsing. This
//   module ONLY returns a validated suggestion; it never touches the
//   database. The caller (tasks.ts) decides what to actually do with it.
// - The model never invents a bucket -- it may only pick from the caller's
//   own existing bucket names, or return null.
// - The model never resolves absolute dates itself (LLM date arithmetic is
//   unreliable). It returns a small integer day-offset from "today" (which
//   the caller supplies); the caller computes the real date deterministically.
// - Any missing API key, network failure, timeout, or malformed/invalid
//   response results in `null` -- the caller must have a deterministic
//   fallback. This must never throw and never block capture for long.
import { z } from "zod";
import { formatLessonPrompt } from "./bucketLessons.js";
import OpenAI from "openai";
import { zodResponseFormat } from "openai/helpers/zod";

const CaptureIntentSchema = z.object({
  cleanTitle: z
    .string()
    .describe("A short, actionable task title derived from the input. If the input is already a good title, return it unchanged."),
  bucketName: z
    .string()
    .nullable()
    .describe("Best-matching bucket name from the provided list of existing buckets, or null if none clearly fits."),
  importance: z.enum(["low", "medium", "high"]).nullable(),
  estimateMinutes: z
    .number()
    .int()
    .nullable()
    .describe("Only set if the user explicitly stated a duration (e.g. '30 min', '2 hours'). Otherwise null."),
  waitingOn: z
    .string()
    .nullable()
    .describe("Who or what this task is blocked on, only if the text clearly implies waiting on someone/something."),
  dateKind: z
    .enum(["none", "soft", "hard"])
    .describe(
      "'hard' only if the text explicitly uses deadline language (due, deadline, by <day>, has to be done by). " +
        "'soft' if it vaguely references a timeframe (this week, sometime soon, this weekend). 'none' if no timeframe at all."
    ),
  dateDaysFromNow: z
    .number()
    .int()
    .min(0)
    .max(365)
    .nullable()
    .describe("Integer days from the provided reference date this task refers to. Null if dateKind is 'none'."),
  timeMinutes: z
    .number()
    .int()
    .min(0)
    .max(1439)
    .nullable()
    .describe("Minutes after local midnight when the text names a clock time. 3pm is 900, noon is 720. Null when no clock time is named."),
  repeat: z
    .enum(["none", "daily", "weekly", "monthly"])
    .describe("'every Monday' is weekly, 'every day' daily, 'every month' or 'the 2nd Friday of each month' monthly. 'none' for a one-off."),
  repeatWeekday: z
    .number()
    .int()
    .min(0)
    .max(6)
    .nullable()
    .describe("0=Sunday..6=Saturday. The named day for a weekly repeat, or the weekday of a monthly 'Nth weekday' repeat. Otherwise null."),
  repeatWeekOfMonth: z
    .number()
    .int()
    .min(-1)
    .max(5)
    .nullable()
    .describe("Monthly only: which week of the month. '2nd Friday' is 2, 'last Monday' is -1. Otherwise null."),
  repeatMonthday: z
    .number()
    .int()
    .min(1)
    .max(31)
    .nullable()
    .describe("Monthly only: a day of the month such as 'on the 15th'. Otherwise null."),
});

export type CaptureIntent = z.infer<typeof CaptureIntentSchema>;

export interface ParseCaptureContext {
  /** Reference "today" date (YYYY-MM-DD, in the user's own timezone) so the
   *  model's day-offset is computed relative to the right day. */
  todayISO: string;
  /** Weekday name for todayISO (e.g. "Tuesday"). Given explicitly so the
   *  model never has to derive day-of-week from a bare ISO date itself. */
  todayWeekday: string;
  /** Pre-computed map of weekday → days-from-today for the soonest
   *  strictly-future occurrence of each weekday. The model MUST look
   *  offsets up here rather than computing them -- LLMs silently get
   *  weekday arithmetic wrong (verified twice in Phase 2 smoke tests). */
  upcomingWeekdayOffsets: Record<string, number>;
  /** This user's existing, non-archived bucket names. The model may only
   *  choose from this list (or null) -- never invent a new one. */
  bucketNames: string[];
  /** Placements the user made by hand. The model should follow a close match. */
  lessons?: { phrase: string; bucketName: string }[];
}

const PARSE_TIMEOUT_MS = 6000;

let cachedClient: OpenAI | null | undefined;

function getClient(): OpenAI | null {
  if (cachedClient !== undefined) return cachedClient;
  const apiKey = process.env.OPENAI_API_KEY;
  cachedClient = apiKey ? new OpenAI({ apiKey }) : null;
  return cachedClient;
}

function buildSystemPrompt(context: ParseCaptureContext): string {
  // Pre-formatted lookup table so the model never has to do day-of-week
  // arithmetic. Example: "Friday=3, Saturday=4, ..."
  const offsetTable = Object.entries(context.upcomingWeekdayOffsets)
    .map(([day, offset]) => `${day}=${offset}`)
    .join(", ");

  return (
    "Be conservative: when unsure, prefer null over guessing. Never fabricate a deadline the user didn't imply. " +
    `Today's reference date is ${context.todayISO} (a ${context.todayWeekday}). ` +
    "When the text names a weekday (\"Friday\", \"next Friday\", \"this Friday\", \"on Monday\"), " +
    "set dateDaysFromNow to the matching value from this pre-computed lookup table -- do NOT compute the offset yourself: " +
    `${offsetTable}. ` +
    "(\"this Friday\" and \"next Friday\" both use the same soonest-upcoming Friday from the table; " +
    "the linguistic distinction is too ambiguous to resolve otherwise.) " +
    "If the text names a clock time, set timeMinutes to minutes after local midnight (3pm = 900, noon = 720). " +
    "Otherwise timeMinutes is null. Morning, afternoon, or evening without a clock is null. " +
    "A repeating task (every Monday, daily, monthly, the 2nd Friday of each month) sets repeat and its fields, " +
    "leaves dateKind 'none', and keeps the schedule words out of cleanTitle. " +
    `Existing buckets the user can be matched to (choose exactly one of these or null, never invent a new one): ${
      context.bucketNames.length > 0 ? context.bucketNames.join(", ") : "(none yet)"
    }. ` +
    formatLessonPrompt(context.lessons ?? [])
  );
}

/**
 * Attempts to parse free-form capture text into structured suggestions.
 * Returns null (never throws) if AI assistance is unavailable, disabled,
 * slow, or returns something that doesn't validate -- callers must always
 * have a deterministic fallback for the null case.
 */
export async function parseCaptureText(text: string, context: ParseCaptureContext): Promise<CaptureIntent | null> {
  const client = getClient();
  if (!client) return null;

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), PARSE_TIMEOUT_MS);

  try {
    const completion = await client.chat.completions.create(
      {
        model: "gpt-4o-mini",
        // This is a structured-extraction task, not a creative one -- pin
        // temperature to 0 for consistent, repeatable field detection.
        // (Verified during Phase 2 smoke testing: at default temperature,
        // identical input to this exact prompt missed an explicit "next
        // friday" date reference in 3 of 4 back-to-back calls.)
        temperature: 0,
        messages: [
          {
            role: "system",
            content:
              "You extract structured task metadata from a single line of free-form text a user typed into a quick-capture box. " +
              buildSystemPrompt(context),
          },
          { role: "user", content: text },
        ],
        response_format: zodResponseFormat(CaptureIntentSchema, "capture_intent"),
      },
      { signal: controller.signal }
    );

    const raw = completion.choices[0]?.message?.content;
    if (!raw) return null;

    const result = CaptureIntentSchema.safeParse(JSON.parse(raw));
    if (!result.success) return null;

    // Defense in depth: even though the model was told the valid bucket
    // list, double-check it didn't invent one anyway.
    if (result.data.bucketName && !context.bucketNames.includes(result.data.bucketName)) {
      return { ...result.data, bucketName: null };
    }

    return result.data;
  } catch {
    // Network error, timeout, invalid JSON, API error -- always degrade
    // to "no suggestion" rather than let a flaky external API break capture.
    return null;
  } finally {
    clearTimeout(timeout);
  }
}
