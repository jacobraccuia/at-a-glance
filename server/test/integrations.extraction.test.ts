import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("../src/lib/assistant/live/openaiHttp.js", () => ({ createResponse: vi.fn() }));

import { createResponse } from "../src/lib/assistant/live/openaiHttp.js";
import { extractCandidates, nextStepWithDetails } from "../src/lib/integrations/extraction.js";

const candidate = {
  title: "Send Sam the updated deck",
  nextStep: "Email the deck to Sam",
  contact: "Sam",
  group: "my_actions",
  ownerName: "Jacob",
  personalOwner: "Jacob",
  ownershipConfidence: "explicit",
  ownershipNote: null,
  priority: null,
  priorityBasis: null,
  dueText: null,
  deadlineType: null,
  evidenceQuote: null,
  speakerLabel: null,
  containsRestrictedHint: false,
  details: ["Add Q3 numbers", "Fix the logo on slide 4"],
  summary: "  Sam asked for the deck before Thursday's board prep.  ",
};

describe("meeting extraction", () => {
  afterEach(() => {
    vi.mocked(createResponse).mockReset();
    delete process.env.INTEGRATION_MODEL;
  });

  it("folds merged sub-items into the next step", () => {
    expect(nextStepWithDetails("Email the deck to Sam", ["Add Q3 numbers", "add q3 numbers", "Fix the logo"])).toBe(
      "Email the deck to Sam\n• Add Q3 numbers\n• Fix the logo"
    );
    expect(nextStepWithDetails(null, [])).toBeNull();
    expect(nextStepWithDetails(null, ["Add Q3 numbers"])).toBe("• Add Q3 numbers");
  });

  it("returns notes apart from tasks and clips long lists instead of failing", async () => {
    process.env.INTEGRATION_MODEL = "test-model";
    const notes = Array.from({ length: 40 }, (_, i) => `Note ${i}`);
    vi.mocked(createResponse).mockResolvedValue({
      outputText: JSON.stringify({
        coverageNote: null,
        notes,
        candidates: [{ ...candidate, details: Array.from({ length: 12 }, (_, i) => `Step ${i}`) }],
      }),
      inputTokens: 10,
      outputTokens: 10,
    } as never);
    const result = await extractCandidates({
      transcriptText: "hi",
      notesText: "",
      identityNames: ["Jacob"],
      timezone: "UTC",
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.data.candidates).toHaveLength(1);
    expect(result.data.candidates[0].details).toHaveLength(8);
    expect(result.data.candidates[0].summary).toBe("Sam asked for the deck before Thursday's board prep.");
    expect(result.data.notes).toHaveLength(25);
    expect(result.data.notes?.[0]).toBe("Note 0");
  });
});
