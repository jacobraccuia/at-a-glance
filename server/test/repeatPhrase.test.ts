import { describe, it, expect } from "vitest";
import { captureRepeat, describeRepeat, parseRepeatPhrase, stripRepeatPhrase } from "../src/lib/repeatPhrase.js";
import { generateOccurrenceDates, nthWeekdayOfMonth } from "../src/lib/recurrence.js";

describe("nthWeekdayOfMonth", () => {
  it("finds the 2nd Friday", () => {
    expect(nthWeekdayOfMonth(2027, 0, 5, 2)).toBe(8); // Jan 2027
    expect(nthWeekdayOfMonth(2027, 1, 5, 2)).toBe(12); // Feb 2027
  });
  it("finds the last Monday", () => {
    expect(nthWeekdayOfMonth(2027, 4, 1, -1)).toBe(31); // May 31, 2027
  });
  it("returns null for a missing 5th weekday", () => {
    expect(nthWeekdayOfMonth(2027, 1, 5, 5)).toBeNull();
  });
});

describe("monthly Nth weekday occurrences", () => {
  it("lands on the 2nd Friday of each month", () => {
    const dates = generateOccurrenceDates(
      { frequency: "monthly", interval: 1, byWeekday: [5], bySetPos: 2, startDate: "2026-12-17" },
      "2026-12-17",
      "2027-04-30"
    );
    expect(dates).toEqual(["2027-01-08", "2027-02-12", "2027-03-12", "2027-04-09"]);
  });
  it("skips months with no 5th weekday", () => {
    const dates = generateOccurrenceDates(
      { frequency: "monthly", interval: 1, byWeekday: [5], bySetPos: 5, startDate: "2027-01-01" },
      "2027-01-01",
      "2027-04-30"
    );
    expect(dates).toEqual(["2027-01-29", "2027-04-30"]);
  });
});

describe("parseRepeatPhrase", () => {
  it("reads Jacob's monthly task", () => {
    const text = "UPDATE PLUGINS. monthly task on the 2nd friday of each month";
    expect(parseRepeatPhrase(text)).toMatchObject({ frequency: "monthly", byWeekday: [5], bySetPos: 2, explicit: true });
    expect(stripRepeatPhrase(text)).toBe("UPDATE PLUGINS");
  });
  it.each([
    ["Pay rent on the 1st of every month", { frequency: "monthly", byMonthday: 1, bySetPos: null }],
    ["Team sync last Monday of the month", { frequency: "monthly", byWeekday: [1], bySetPos: -1 }],
    ["every 3rd thursday of the month book club", { frequency: "monthly", byWeekday: [4], bySetPos: 3 }],
    ["Call mom every Sunday", { frequency: "weekly", byWeekday: [0] }],
    ["water plants every day", { frequency: "daily" }],
  ])("%s", (text, expected) => {
    expect(parseRepeatPhrase(text)).toMatchObject({ ...expected, explicit: true });
  });
  it("treats a bare 'daily' as a weak cue", () => {
    expect(parseRepeatPhrase("Prep daily standup")).toMatchObject({ frequency: "daily", explicit: false });
  });
  it("is null for a one-off", () => {
    expect(parseRepeatPhrase("Buy milk Friday")).toBeNull();
  });
  it("describes the rule", () => {
    expect(describeRepeat({ frequency: "monthly", byWeekday: [5], byMonthday: null, bySetPos: 2 })).toBe(
      "every month on the 2nd Friday"
    );
    expect(describeRepeat({ frequency: "monthly", byWeekday: [], byMonthday: 22, bySetPos: null })).toBe(
      "every month on the 22nd"
    );
  });
});

describe("captureRepeat", () => {
  const none = { repeat: "none", repeatWeekday: null, repeatWeekOfMonth: null, repeatMonthday: null };
  it("uses the typed ordinal even when the model said one-off", () => {
    expect(captureRepeat("UPDATE PLUGINS. monthly task on the 2nd friday of each month", none)).toEqual({
      frequency: "monthly",
      byWeekday: [5],
      byMonthday: null,
      bySetPos: 2,
    });
  });
  it("keeps a weak cue a one-off when the model said one-off", () => {
    expect(captureRepeat("Prep daily standup", none)).toBeNull();
  });
  it("uses a weak cue when the model was unavailable", () => {
    expect(captureRepeat("Backup laptop weekly", null)).toMatchObject({ frequency: "weekly" });
  });
  it("keeps the model's detail when the words only say monthly", () => {
    expect(
      captureRepeat("Pay invoices monthly", { repeat: "monthly", repeatWeekday: 1, repeatWeekOfMonth: 1, repeatMonthday: null })
    ).toEqual({ frequency: "monthly", byWeekday: [1], byMonthday: null, bySetPos: 1 });
  });
});
