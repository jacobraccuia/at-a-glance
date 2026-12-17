import { describe, it, expect } from "vitest";
import { composeTaskNotes } from "../src/lib/integrations/publish.js";

describe("meeting task notes", () => {
  it("leads with the conversation recap, then next steps, people, and the meeting", () => {
    const notes = composeTaskNotes({
      summary: "Jeff said the label needs the split sheet before Friday's release. You offered to chase the co-writers.",
      nextStep: "Send Jeff the signed split sheet\n• Get Maya's signature",
      contact: "Jeff",
      meetingTitle: "Release sync",
      meetingStartedAt: new Date("2026-12-16T18:00:00Z"),
      timezone: "America/Los_Angeles",
    });
    expect(notes).toBe(
      "Jeff said the label needs the split sheet before Friday's release. You offered to chase the co-writers.\n\n" +
        "Next steps:\nSend Jeff the signed split sheet\n• Get Maya's signature\n" +
        "With: Jeff\n" +
        "From: Release sync (Dec 16)"
    );
  });

  it("still says where a task came from when the model gave no recap", () => {
    expect(composeTaskNotes({ contact: "jeff", meetingTitle: "Weekly" })).toBe("With: jeff\nFrom: Weekly");
    expect(composeTaskNotes({ nextStep: "Call the venue" })).toBe("Next: Call the venue");
    expect(composeTaskNotes({})).toBeNull();
  });
});
