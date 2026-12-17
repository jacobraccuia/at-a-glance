// Deterministic reading of repeat phrases in typed task text, such as
// "every Monday", "daily", "monthly on the 15th" or
// "monthly task on the 2nd Friday of each month".
//
// The AI parsers also return repeat fields, but ordinal weekdays ("2nd
// Friday") are easy for a model to drop, so capture checks this first.
import type { RecurrenceFrequency } from "./recurrence.js";

export interface RepeatSpec {
  frequency: RecurrenceFrequency;
  byWeekday: number[];
  byMonthday: number | null;
  /** Monthly only. 1..5 = first..fifth weekday of the month, -1 = last. */
  bySetPos: number | null;
}

const WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const WEEKDAY_RE = "(sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(?:day|nesday|rsday|urday)?s?";
const ORDINALS: Record<string, number> = {
  first: 1,
  "1st": 1,
  second: 2,
  "2nd": 2,
  third: 3,
  "3rd": 3,
  fourth: 4,
  "4th": 4,
  fifth: 5,
  "5th": 5,
  last: -1,
  final: -1,
};
const ORDINAL_RE = "(first|1st|second|2nd|third|3rd|fourth|4th|fifth|5th|last|final)";

function weekdayIndex(token: string): number {
  const t = token.toLowerCase().slice(0, 3);
  return WEEKDAYS.findIndex((w) => w.startsWith(t));
}

// "monthly", "every month", "each month", "of the month", "a month", "per month"
const MONTH_CUE = /\b(monthly|(?:every|each|per|a|of\s+the|of\s+every|of\s+each|in\s+the)\s+month)\b/i;
const NTH_WEEKDAY = new RegExp(`\\b${ORDINAL_RE}\\s+${WEEKDAY_RE}\\b`, "i");
const MONTH_DAY = /\b(?:the\s+)?([12]?\d|3[01])(?:st|nd|rd|th)\b/i;
const DAILY = /\b(daily|every\s*day|each\s+day)\b/i;
const WEEKLY_DAY = new RegExp(`\\b(?:every|each)\\s+(?:other\\s+)?${WEEKDAY_RE}\\b`, "i");
const WEEKLY_ON = new RegExp(`\\bweekly\\s+on\\s+${WEEKDAY_RE}\\b`, "i");
const WEEKLY = /\b(weekly|every\s+week|each\s+week)\b/i;

export interface RepeatMatch extends RepeatSpec {
  /**
   * True when the wording can only mean a repeat ("every Monday", "2nd Friday
   * of each month"). A bare "daily" or "weekly" can be part of a title
   * ("Prep daily standup"), so it is false there.
   */
  explicit: boolean;
}

const BARE_CUE = /^(monthly|weekly|daily)$/i;

/** Returns the repeat named in the text, or null for a one-off. */
export function parseRepeatPhrase(text: string): RepeatMatch | null {
  const spec = readRepeat(text);
  if (!spec) return null;
  const { cue, ...rest } = spec;
  return { ...rest, explicit: (cue != null && !BARE_CUE.test(cue.trim())) || rest.bySetPos != null };
}

function readRepeat(text: string): (RepeatSpec & { cue: string | null }) | null {
  const monthCue = text.match(MONTH_CUE);
  if (monthCue) {
    const nth = text.match(NTH_WEEKDAY);
    if (nth) {
      const wd = weekdayIndex(nth[2]);
      if (wd >= 0) {
        return {
          frequency: "monthly",
          byWeekday: [wd],
          byMonthday: null,
          bySetPos: ORDINALS[nth[1].toLowerCase()],
          cue: monthCue[0],
        };
      }
    }
    const md = text.match(MONTH_DAY);
    if (md) {
      // "monthly on the 15th" is explicit even though "monthly" alone is not.
      return { frequency: "monthly", byWeekday: [], byMonthday: Number(md[1]), bySetPos: null, cue: `${monthCue[0]} ${md[0]}` };
    }
    return { frequency: "monthly", byWeekday: [], byMonthday: null, bySetPos: null, cue: monthCue[0] };
  }
  const daily = text.match(DAILY);
  if (daily) {
    return { frequency: "daily", byWeekday: [], byMonthday: null, bySetPos: null, cue: daily[0] };
  }
  const weekly = text.match(WEEKLY_DAY) ?? text.match(WEEKLY_ON);
  if (weekly) {
    const wd = weekdayIndex(weekly[1]);
    if (wd >= 0) return { frequency: "weekly", byWeekday: [wd], byMonthday: null, bySetPos: null, cue: weekly[0] };
  }
  const bare = text.match(WEEKLY);
  if (bare) {
    return { frequency: "weekly", byWeekday: [], byMonthday: null, bySetPos: null, cue: bare[0] };
  }
  return null;
}

/** Removes the repeat words so "UPDATE PLUGINS. monthly task on the 2nd friday of each month" becomes "UPDATE PLUGINS". */
export function stripRepeatPhrase(text: string): string {
  const cleaned = text
    .replace(new RegExp(`\\b(?:on\\s+)?(?:the\\s+|every\\s+|each\\s+)?${ORDINAL_RE}\\s+${WEEKDAY_RE}\\b`, "gi"), " ")
    .replace(/\b(?:on\s+)?the\s+([12]?\d|3[01])(?:st|nd|rd|th)\b/gi, " ")
    .replace(/\b(?:of|in)\s+(?:the|every|each)\s+month\b/gi, " ")
    .replace(/\b(?:every|each|per|a)\s+(?:other\s+)?month\b/gi, " ")
    .replace(new RegExp(`\\b(?:every|each)\\s+(?:other\\s+)?${WEEKDAY_RE}\\b`, "gi"), " ")
    .replace(new RegExp(`\\bweekly\\s+on\\s+${WEEKDAY_RE}\\b`, "gi"), " ")
    .replace(/\b(?:every|each)\s+(?:day|week)\b/gi, " ")
    .replace(/\b(monthly|weekly|daily|everyday)(\s+(?:recurring\s+|repeating\s+)?(?:task|reminder|todo|to-do))?\b/gi, " ")
    .replace(/\b(?:recurring|repeating)\s+(?:task|reminder)\b/gi, " ")
    .replace(/\s+/g, " ")
    .replace(/^[\s.,;:\-–—]+|[\s.,;:\-–—]+$/g, "")
    .trim();
  return cleaned || text.trim();
}

const ORDINAL_WORDS: Record<number, string> = { 1: "1st", 2: "2nd", 3: "3rd", 4: "4th", 5: "5th", [-1]: "last" };
const DAY_NAMES = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

/** "every month on the 2nd Friday", "every Monday", "every day". */
export function describeRepeat(spec: RepeatSpec): string {
  if (spec.frequency === "daily") return "every day";
  if (spec.frequency === "weekly") {
    return spec.byWeekday.length > 0 ? `every ${spec.byWeekday.map((d) => DAY_NAMES[d]).join(", ")}` : "every week";
  }
  if (spec.bySetPos != null && spec.byWeekday.length > 0) {
    return `every month on the ${ORDINAL_WORDS[spec.bySetPos] ?? `${spec.bySetPos}th`} ${DAY_NAMES[spec.byWeekday[0]]}`;
  }
  if (spec.byMonthday != null) return `every month on the ${ordinalDay(spec.byMonthday)}`;
  return "every month";
}

function ordinalDay(n: number): string {
  const tail = n % 100 >= 11 && n % 100 <= 13 ? "th" : ["th", "st", "nd", "rd"][n % 10] ?? "th";
  return `${n}${tail}`;
}

/** The flat repeat fields the AI parsers return. */
export interface RepeatFields {
  repeat?: string | null;
  repeatWeekday?: number | null;
  repeatWeekOfMonth?: number | null;
  repeatMonthday?: number | null;
}

/** Builds a spec from the AI parsers' flat fields. */
export function specFromFields(fields: RepeatFields): RepeatSpec | null {
  const f = fields.repeat;
  if (f !== "daily" && f !== "weekly" && f !== "monthly") return null;
  const wd = fields.repeatWeekday != null && fields.repeatWeekday >= 0 && fields.repeatWeekday <= 6 ? fields.repeatWeekday : null;
  if (f === "daily") return { frequency: "daily", byWeekday: [], byMonthday: null, bySetPos: null };
  if (f === "weekly") return { frequency: "weekly", byWeekday: wd != null ? [wd] : [], byMonthday: null, bySetPos: null };
  const pos = fields.repeatWeekOfMonth;
  if (wd != null && pos != null && ((pos >= 1 && pos <= 5) || pos === -1)) {
    return { frequency: "monthly", byWeekday: [wd], byMonthday: null, bySetPos: pos };
  }
  const md = fields.repeatMonthday;
  return {
    frequency: "monthly",
    byWeekday: [],
    byMonthday: md != null && md >= 1 && md <= 31 ? md : null,
    bySetPos: null,
  };
}

/**
 * The repeat for one captured item. Typed words such as "2nd Friday of each
 * month" win, since the model can drop the ordinal. A bare "daily" or
 * "weekly" only counts when the model also read a repeat, or when the model
 * was not available, so a title like "Prep daily standup" stays a one-off.
 */
export function captureRepeat(typed: string | null, intent: RepeatFields | null): RepeatSpec | null {
  const fromWords = typed ? parseRepeatPhrase(typed) : null;
  const fromModel = intent ? specFromFields(intent) : null;
  if (fromWords && (fromWords.explicit || fromModel || !intent)) {
    const { explicit: _explicit, ...spec } = fromWords;
    // Keep the model's detail when the words were only "monthly"/"weekly".
    if (
      fromModel &&
      fromModel.frequency === spec.frequency &&
      spec.byWeekday.length === 0 &&
      spec.byMonthday == null &&
      spec.bySetPos == null
    ) {
      return fromModel;
    }
    return spec;
  }
  return fromModel;
}
