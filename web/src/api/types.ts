export interface User {
  id: string;
  email: string;
  displayName: string;
  timezone: string;
  isGuest?: boolean;
}

export interface Bucket {
  id: string;
  name: string;
  color: string | null;
  icon: string | null;
  sortOrder: number;
  isDefault?: boolean;
  archivedAt: string | null;
}

export type TaskStatus = "captured" | "active" | "completed" | "dropped";
export type Importance = "low" | "medium" | "high";
export type Effort = "low" | "medium" | "high";

export interface Task {
  id: string;
  title: string;
  notes: string | null;
  /** Prep runs for this task, newest state per version. */
  preps?: { mode: "short" | "full"; status: "running" | "done" | "failed"; updatedAt: string }[];
  status: TaskStatus;
  bucketId: string | null;
  bucket?: Bucket | null;
  goalId: string | null;
  attentionDate: string | null;
  hardDeadline: string | null;
  deadlineSource: "explicit" | "inferred" | null;
  estimateMinutes: number | null;
  actualMinutes: number | null;
  importance: Importance;
  effort: Effort | null;
  waitingOn: string | null;
  recurrenceRuleId: string | null;
  recurrenceRule?: RecurrenceRule | null;
  snoozedUntil: string | null;
  completedAt: string | null;
  droppedAt: string | null;
  createdAt: string;
  occurrences?: TaskOccurrence[];
}

export interface RecurrenceRule {
  frequency: "daily" | "weekly" | "monthly";
  interval: number;
  byWeekday: number[];
  byMonthday: number | null;
  /** Monthly only: week of the month for byWeekday[0]. 1..5, or -1 for the last. */
  bySetPos?: number | null;
  startDate: string;
  endDate: string | null;
}

export type OccurrenceStatus = "pending" | "completed" | "skipped";

export interface TaskOccurrence {
  id: string;
  taskId: string;
  occurrenceDate: string;
  status: OccurrenceStatus;
  completedAt: string | null;
  createdAt?: string;
  task?: Task;
}

export interface TodayViewResponse {
  tasks: Task[];
  occurrences: TaskOccurrence[];
}

export interface Stats {
  completedThisWeek: number;
  activeBacklog: number;
  byBucket: { bucketId: string | null; count: number }[];
}

export type PrepMode = "short" | "full";

export interface PrepItem {
  title: string;
  detail: string;
  url: string | null;
}

export interface PrepResult {
  summary: string;
  overview: string;
  options: PrepItem[];
  steps: PrepItem[];
  tips: string[];
  links: { title: string; url: string }[];
  caveats: string[];
  questions: string[];
}

export interface TaskPrep {
  id: string;
  mode: PrepMode;
  status: "running" | "done" | "failed";
  context: string | null;
  result: (PrepResult & { added?: number[] }) | null;
  error: string | null;
  updatedAt: string;
}

export interface TaskPrepState {
  short: TaskPrep | null;
  full: TaskPrep | null;
  notes: string | null;
}
