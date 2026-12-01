export type RecentUndo =
  | { kind: "reopen" }
  | { kind: "horizon"; horizon: "today" | "tomorrow" | "nextWeek" | "later" };

export type RecentRow = {
  id: string;
  taskId: string;
  title: string;
  action: string;
  undo: RecentUndo;
  at: number;
};

const KEY = "taskr.recent";

export function readRecent(): RecentRow[] {
  try {
    const raw = localStorage.getItem(KEY);
    const rows = raw ? (JSON.parse(raw) as RecentRow[]) : [];
    return Array.isArray(rows) ? rows : [];
  } catch {
    return [];
  }
}

export function pushRecent(row: Omit<RecentRow, "id" | "at">) {
  const next = [{ ...row, id: crypto.randomUUID(), at: Date.now() }, ...readRecent()].slice(0, 20);
  localStorage.setItem(KEY, JSON.stringify(next));
  window.dispatchEvent(new Event("taskr-recent"));
}

export function dropRecent(id: string) {
  localStorage.setItem(KEY, JSON.stringify(readRecent().filter((row) => row.id !== id)));
  window.dispatchEvent(new Event("taskr-recent"));
}
