import { describe, it, expect } from "vitest";
import { decidePublication, evidenceForViewer, isMe, isUsersAction } from "../src/lib/integrations/policy.js";
import { meetingPeople } from "../src/lib/integrations/worker.js";
import { quoteInSource } from "../src/lib/integrations/extraction.js";
import { parseKrispWebhook } from "../src/lib/integrations/krisp/webhook.js";
import sample from "./fixtures/krisp-webhook-sample.json";

const basePolicy = {
  processingAllowed: true,
  publicationMode: "review" as const,
  automaticPublish: false,
  exclusionRules: {},
  selection: {},
  retentionDays: null,
  allowSharedMeetings: false,
};

describe("publication policy", () => {
  it("allows a useful contact action under review", () => {
    const preview = decidePublication(
      {
        title: "Contact Blackstone",
        nextStep: "Contact Blackstone",
        contact: "Blackstone",
        group: "my_actions",
        ownershipConfidence: "explicit",
      },
      basePolicy
    );
    expect(preview.title).toBe("Contact Blackstone");
    expect(preview.outcome).toBe("review");
  });

  it("holds a confidential acquisition title instead of publishing a generic substitute", () => {
    const preview = decidePublication(
      {
        title: "Prepare acquisition offer for Blackstone",
        nextStep: "Prepare acquisition offer for Blackstone",
        contact: "Blackstone",
        group: "my_actions",
        ownershipConfidence: "explicit",
      },
      { ...basePolicy, publicationMode: "automatic", automaticPublish: true }
    );
    expect(preview.outcome).toBe("review");
    expect(preview.reason).toMatch(/restricted|cannot be published/i);
  });

  it("keeps waiting items restricted", () => {
    const preview = decidePublication(
      {
        title: "Justin will send the deck",
        nextStep: "Wait for Justin",
        contact: "Justin",
        group: "waiting",
        ownershipConfidence: "explicit",
      },
      { ...basePolicy, publicationMode: "automatic", automaticPublish: true }
    );
    expect(preview.outcome).toBe("keep_restricted");
  });

  it("keeps only an action Krisp named as the user's", () => {
    const names = ["Jacob Raccuia"];
    expect(
      isUsersAction(
        { title: "Pay Yanila in Banco Popular", ownerName: "Jacob Raccuia", group: "my_actions" },
        names
      )
    ).toBe(true);
    expect(
      isUsersAction(
        { title: "Discuss with Jacob Raccuia the Slack disconnection", ownerName: "Jacob Raccuia", group: "my_actions" },
        names
      )
    ).toBe(false);
    expect(
      isUsersAction(
        { title: "Create app for Stripe", ownerName: "Alex", group: "my_actions" },
        names
      )
    ).toBe(false);
    expect(
      isUsersAction(
        { title: "Send the deck", ownerName: "Jacob", group: "waiting" },
        names
      )
    ).toBe(false);
    expect(
      isUsersAction(
        { title: "Add a question to {{Speaker}}", ownerName: "Jacob Raccuia", group: "my_actions" },
        names
      )
    ).toBe(false);
  });

  it("keeps my actions when no owner is named, and drops ones named for someone else", () => {
    const names = ["Jacob Raccuia"];
    expect(isUsersAction({ title: "Send the Q1 deck to Blackstone", group: "my_actions" }, names)).toBe(true);
    expect(isUsersAction({ title: "Send the Q1 deck", ownerName: "Me", group: "my_actions" }, names)).toBe(true);
    expect(isUsersAction({ title: "Send the Q1 deck", personalOwner: "Jacob", ownerName: "Speaker 2", group: "my_actions" }, names)).toBe(true);
    expect(isUsersAction({ title: "Send the Q1 deck", personalOwner: "Alex Kim", group: "my_actions" }, names)).toBe(false);
    expect(isUsersAction({ title: "Send the Q1 deck", group: "waiting" }, names)).toBe(false);
    expect(isUsersAction({ title: "Send the Q1 deck", group: "my_actions" }, [])).toBe(true);
  });

  it("leaves you out of the people and speaker on your own items", () => {
    const names = ["Jacob Raccuia"];
    expect(isMe("{{Jacob Raccuia}}", names)).toBe(true);
    expect(isMe("Jacob", names)).toBe(true);
    expect(isMe("Alex Kim", names)).toBe(false);
    expect(meetingPeople({ "1": "Jacob Raccuia", "2": "Alex Kim", "3": "Speaker 3" }, names)).toEqual(["Alex Kim"]);
    expect(evidenceForViewer({ quote: "q", speaker: "Jacob Raccuia", people: ["Jacob Raccuia", "Alex Kim"] }, names)).toEqual({
      quote: "q",
      speaker: null,
      people: ["Alex Kim"],
    });
    expect(evidenceForViewer({ speaker: "Alex Kim", people: [] }, names)).toEqual({ speaker: "Alex Kim", people: [] });
  });

  it("requires evidence quotes to appear in the source", () => {
    expect(quoteInSource("I will contact Blackstone tomorrow.", "Hello. I will contact Blackstone tomorrow.")).toBe(true);
    expect(quoteInSource("secret deal terms", "Hello. I will contact Blackstone tomorrow.")).toBe(false);
  });

  it("parses the sanitized Krisp webhook sample", () => {
    const event = parseKrispWebhook(sample);
    expect(event?.providerEventId).toBe("evt_sample_001");
    expect(event?.providerObjectId).toBe("019a4988d3f4755ea05e0ad1c5a1eaea");
    expect(parseKrispWebhook({ hello: "world" })).toBeNull();
  });
});
