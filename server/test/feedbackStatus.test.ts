import { describe, expect, it } from "vitest";
import { describeFeedback, prNumberFrom, pullRequestUpdate, reviewFromLabels } from "../src/lib/features/requests.js";

const base = {
  id: "f1",
  title: "Dark mode",
  prUrl: "https://github.com/acme/app/pull/21",
  createdAt: new Date("2026-12-10T12:00:00Z"),
};

describe("feedback pull request status", () => {
  it("reads the PR number from its URL", () => {
    expect(prNumberFrom(base.prUrl)).toBe(21);
    expect(prNumberFrom(null)).toBeNull();
  });

  it("reads the review label", () => {
    expect(reviewFromLabels([{ name: "feedback: needs you" }])).toBe("needs_you");
    expect(reviewFromLabels([{ name: "Feedback: Ready for you" }])).toBe("ready_for_you");
    expect(reviewFromLabels([{ name: "feedback: merged automatically" }])).toBe("automatic");
    expect(reviewFromLabels([{ name: "bug" }])).toBeNull();
    expect(reviewFromLabels(undefined)).toBeNull();
  });

  it("maps a pull request to merged, closed, or open", () => {
    expect(pullRequestUpdate({ state: "closed", merged_at: "2026-12-12T08:00:00Z", labels: [] }))
      .toEqual({ status: "merged", review: null, resolvedAt: new Date("2026-12-12T08:00:00Z") });
    expect(pullRequestUpdate({ state: "closed", merged_at: null, closed_at: "2026-12-11T08:00:00Z" }))
      .toEqual({ status: "closed", review: null, resolvedAt: new Date("2026-12-11T08:00:00Z") });
    expect(pullRequestUpdate({ state: "open", labels: [{ name: "feedback: needs you" }] }))
      .toEqual({ status: "ready", review: "needs_you", resolvedAt: null });
  });

  it("says where each item stands", () => {
    expect(describeFeedback({ ...base, status: "ready" })).toEqual({ statusText: "PR #21 open, not merged yet", tone: "accent" });
    expect(describeFeedback({ ...base, status: "ready", review: "needs_you" }).tone).toBe("attention");
    expect(describeFeedback({ ...base, status: "merged", resolvedAt: new Date("2026-12-12T03:00:00Z") }, "America/New_York"))
      .toEqual({ statusText: "Merged Dec 11 (PR #21)", tone: "success" });
    expect(describeFeedback({ ...base, status: "merged", review: "automatic", resolvedAt: new Date("2026-12-12T15:00:00Z") }).statusText)
      .toBe("Merged automatically Dec 12 (PR #21)");
    expect(describeFeedback({ ...base, status: "closed", resolvedAt: new Date("2026-12-12T15:00:00Z") }).statusText)
      .toBe("Closed without merging Dec 12 (PR #21)");
    expect(describeFeedback({ ...base, prUrl: null, status: "stored" }).statusText).toBe("Not built yet");
  });
});
