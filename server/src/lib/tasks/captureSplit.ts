// Decides how many tasks a quick-capture entry holds, without AI.
//
// One line is one task, even with "and" or commas in it: "edit contract
// and email brittany" is a single thing to do. It only splits when the
// person clearly wrote a list: separate lines, or items separated by
// semicolons. List markers like "- ", "• ", "1. " or "[ ] " are dropped.

export const MAX_CAPTURE_ITEMS = 20;

const LIST_MARKER = /^(?:[-*•–—]|\d{1,2}[.)]|\[[ xX]?\])\s+/;

export function splitCaptureText(text: string): string[] {
  const items = text
    .split(/\r?\n/)
    .flatMap((line) => line.split(";"))
    .map((part) => part.trim().replace(LIST_MARKER, "").trim())
    .filter(Boolean)
    .slice(0, MAX_CAPTURE_ITEMS);
  return items.length > 0 ? items : [text.trim()];
}
