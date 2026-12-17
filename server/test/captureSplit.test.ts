import { describe, expect, it } from "vitest";
import { MAX_CAPTURE_ITEMS, splitCaptureText } from "../src/lib/tasks/captureSplit.js";

describe("splitCaptureText", () => {
  it("keeps one line as one task, even with 'and' or commas", () => {
    expect(splitCaptureText("edit contract and email brittany")).toEqual(["edit contract and email brittany"]);
    expect(splitCaptureText("email John, Sarah and Mike about the gig")).toEqual([
      "email John, Sarah and Mike about the gig",
    ]);
    expect(splitCaptureText("UPDATE PLUGINS. monthly task on the 2nd friday")).toEqual([
      "UPDATE PLUGINS. monthly task on the 2nd friday",
    ]);
  });

  it("splits separate lines and drops blank ones", () => {
    expect(splitCaptureText("call the vet\n\npay the electric bill\r\nreturn library books")).toEqual([
      "call the vet",
      "pay the electric bill",
      "return library books",
    ]);
  });

  it("splits on semicolons", () => {
    expect(splitCaptureText("edit contract; email brittany")).toEqual(["edit contract", "email brittany"]);
  });

  it("drops list markers", () => {
    expect(splitCaptureText("- one\n* two\n• three\n1. four\n2) five\n[ ] six\n[x] seven")).toEqual([
      "one",
      "two",
      "three",
      "four",
      "five",
      "six",
      "seven",
    ]);
  });

  it("leaves numbers that are part of the task alone", () => {
    expect(splitCaptureText("3 eggs and milk")).toEqual(["3 eggs and milk"]);
    expect(splitCaptureText("1.5 hours on the mix")).toEqual(["1.5 hours on the mix"]);
  });

  it("caps a long paste", () => {
    const text = Array.from({ length: 30 }, (_, i) => `task ${i}`).join("\n");
    expect(splitCaptureText(text)).toHaveLength(MAX_CAPTURE_ITEMS);
  });
});
