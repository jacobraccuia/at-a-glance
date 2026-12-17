import { useRef, useState, type FormEvent, type KeyboardEvent } from "react";
import { api } from "../api/client";
import { ArrowRightIcon } from "./icons";

// Fast dump. No date lands on Today. A named day lands in that horizon.
const MAX_ROWS = 8;

const PLACE: Record<string, string> = {
  today: "Today",
  tomorrow: "Tomorrow",
  nextWeek: "Upcoming",
  later: "Later",
};

export function QuickCapture({ onCaptured, bucketId }: { onCaptured: (line: string) => void; bucketId?: string }) {
  const [text, setText] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const textareaRef = useRef<HTMLTextAreaElement>(null);

  function autoResize(el: HTMLTextAreaElement) {
    el.style.height = "auto";
    const lineHeight = parseFloat(getComputedStyle(el).lineHeight || "20");
    const maxHeight = lineHeight * MAX_ROWS;
    el.style.height = `${Math.min(el.scrollHeight, maxHeight)}px`;
  }

  async function submit() {
    const trimmed = text.trim();
    if (!trimmed) return;
    setSubmitting(true);
    try {
      const created = await api.post<{ title: string; horizon?: string; repeatLine?: string }[]>("/tasks/quick-capture", {
        text: trimmed,
        addToToday: true,
        bucketId,
      });
      setText("");
      if (textareaRef.current) textareaRef.current.style.height = "auto";
      onCaptured(savedNote(created));
    } finally {
      setSubmitting(false);
    }
  }

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    submit();
  }

  function onKeyDown(e: KeyboardEvent<HTMLTextAreaElement>) {
    if (e.key === "Enter" && !e.shiftKey) {
      e.preventDefault();
      submit();
    }
  }

  return (
    <form onSubmit={onSubmit} className="quick-capture">
      <textarea
        ref={textareaRef}
        rows={1}
        value={text}
        onChange={(e) => {
          setText(e.target.value);
          autoResize(e.target);
        }}
        onKeyDown={onKeyDown}
        placeholder="Add a task..."
        disabled={submitting}
        aria-label="Quick add"
      />
      <button
        type="submit"
        className="capture-submit"
        disabled={submitting || !text.trim()}
        aria-label="Add"
        title="Add (or press Enter)"
      >
        <ArrowRightIcon />
      </button>
    </form>
  );
}

function savedNote(tasks: { horizon?: string; repeatLine?: string }[]): string {
  if (tasks.length === 1 && tasks[0].repeatLine) {
    const line = tasks[0].repeatLine;
    return `Repeats ${line}.`;
  }
  const places = [...new Set(tasks.map((t) => PLACE[t.horizon ?? "later"] ?? "Later"))];
  const where = (name: string) => (name === "Today" || name === "Tomorrow" ? "on" : "in");
  if (tasks.length === 1) {
    const name = places[0];
    return `${where(name) === "on" ? "On" : "In"} ${name}.`;
  }
  if (places.length === 1) {
    const name = places[0];
    return tasks.length === 2 ? `Both ${where(name)} ${name}.` : `${tasks.length} ${where(name)} ${name}.`;
  }
  return "Each one found its day.";
}
