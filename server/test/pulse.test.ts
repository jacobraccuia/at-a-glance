import { describe, expect, it } from "vitest";
import { buildPulse } from "../src/lib/stats/pulse.js";

describe("pulse", () => {
  it("counts made, solved, and how early a timed task finished", () => {
    const pulse = buildPulse({
      tasks: [
        {
          status: "active",
          createdAt: new Date("2026-12-01T00:00:00Z"),
          completedAt: null,
          attentionDate: null,
          hardDeadline: null,
        },
        {
          status: "completed",
          createdAt: new Date("2026-12-01T00:00:00Z"),
          completedAt: new Date("2026-12-01T02:00:00Z"),
          attentionDate: null,
          hardDeadline: new Date("2026-12-01T03:00:00Z"),
        },
      ],
      occurrences: [],
      weekStart: new Date("2026-11-25T00:00:00Z"),
      tz: "UTC",
      activeBacklog: 1,
      byBucket: [],
    });
    expect(pulse.made).toBe(2);
    expect(pulse.madeThisWeek).toBe(2);
    expect(pulse.solved).toBe(1);
    expect(pulse.solvedThisWeek).toBe(1);
    expect(pulse.completedThisWeek).toBe(1);
    expect(pulse.typicalSolveMinutes).toBe(120);
    expect(pulse.dueMedianMinutes).toBe(-60);
    expect(pulse.dueEarly).toBe(1);
  });

  it("treats a date-only due as that calendar day", () => {
    const pulse = buildPulse({
      tasks: [
        {
          status: "completed",
          createdAt: new Date("2026-12-01T00:00:00Z"),
          completedAt: new Date("2026-12-01T20:00:00Z"),
          attentionDate: null,
          hardDeadline: new Date("2026-12-01T00:00:00Z"),
        },
      ],
      occurrences: [],
      weekStart: new Date("2026-11-01T00:00:00Z"),
      tz: "America/Denver",
      activeBacklog: 0,
      byBucket: [],
    });
    expect(pulse.dueOnTime).toBe(1);
    expect(pulse.dueMedianMinutes).toBe(0);
  });
});
