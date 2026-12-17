import type { RecurrenceRule } from "../api/types";

const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const SHORT = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const POSITIONS: Record<number, string> = { 1: "1st", 2: "2nd", 3: "3rd", 4: "4th", 5: "5th", [-1]: "last" };

/** "Every month on the 2nd Friday", the same wording the apps use. */
export function repeatLine(rule: RecurrenceRule): string {
  const n = Math.max(1, rule.interval || 1);
  if (rule.frequency === "daily") return n === 1 ? "Every day" : `Every ${n} days`;
  if (rule.frequency === "monthly") {
    const unit = n === 1 ? "month" : `${n} months`;
    const weekday = rule.byWeekday[0];
    if (rule.bySetPos != null && weekday != null) {
      return `Every ${unit} on the ${POSITIONS[rule.bySetPos] ?? `${rule.bySetPos}th`} ${DAYS[weekday]}`;
    }
    if (rule.byMonthday != null) return `Every ${unit} on day ${rule.byMonthday}`;
    return `Every ${unit}`;
  }
  const unit = n === 1 ? "week" : `${n} weeks`;
  const days = rule.byWeekday.map((d) => SHORT[d]).filter(Boolean);
  return days.length > 0 ? `Every ${unit} on ${days.join(", ")}` : `Every ${unit}`;
}
