import { useState } from "react";
import type { Bucket, Task } from "../api/types";
import { doneIn } from "../lib/doneIn";
import { useCelebrate } from "../hooks/useCelebrate";
import { useSwipeRow } from "../hooks/useSwipeRow";
import { DoneSparkles } from "./DoneSparkles";
import { TaskEditPanel } from "./TaskEditPanel";
import { CheckIcon, SnoozeIcon, ArchiveIcon, DropIcon } from "./icons";
import { pushRecent } from "../recent";

type Place = "past" | "today" | "tomorrow" | "nextWeek" | "later";

const PLACE_LABEL: Record<Place, string> = {
  past: "Past",
  today: "Today",
  tomorrow: "Tomorrow",
  nextWeek: "Upcoming",
  later: "Later",
};

function nextPlaces(place: Place): Array<"today" | "tomorrow" | "nextWeek" | "later"> {
  if (place === "past") return ["today", "tomorrow", "later"];
  if (place === "today") return ["tomorrow", "nextWeek", "later"];
  if (place === "tomorrow") return ["nextWeek", "later"];
  if (place === "nextWeek") return ["later"];
  return [];
}

interface Props {
  task: Task;
  onComplete: () => void;
  onUndo: () => void;
  onMove: (horizon: "today" | "tomorrow" | "nextWeek" | "later") => void;
  onDrop: () => void;
  onArchive: () => void;
  onAddToToday?: () => void;
  buckets?: Bucket[];
  onDetailsSaved?: () => void;
  /** Open the details panel on first render (home easy-win tap). */
  startDetailsOpen?: boolean;
  /** All buckets already names the place, so the row chip is just noise. */
  showBucket?: boolean;
  onCommitChange?: (committed: boolean) => void;
  /** Where this row already sits. A right swipe offers the next place. */
  place?: Place;
}

/** "Prepping" while a run is going (ignoring one stuck for over 6 minutes), "Prepped" once one is done. */
function prepLabel(task: Task): string | null {
  const preps = task.preps ?? [];
  const fresh = (p: { updatedAt: string }) => Date.now() - new Date(p.updatedAt).getTime() < 6 * 60 * 1000;
  if (preps.some((p) => p.status === "running" && fresh(p))) return "Prepping";
  if (preps.some((p) => p.status === "done")) return "Prepped";
  return null;
}

export function TaskRow({
  task,
  onComplete,
  onUndo,
  onMove,
  onDrop,
  onArchive,
  buckets,
  onDetailsSaved,
  startDetailsOpen = false,
  showBucket = true,
  onCommitChange,
  place = "today",
}: Props) {
  const isDone = task.status === "completed";
  const span = isDone ? doneIn(task.createdAt, task.completedAt) : null;
  const [detailsOpen, setDetailsOpen] = useState(startDetailsOpen);
  const [stamp, setStamp] = useState<string | null>(null);
  const { poof, celebrate } = useCelebrate(onComplete);

  function done() {
    if (stamp || poof) return;
    setStamp("Done");
    celebrate();
  }

  function act(label: string, run: () => void) {
    if (stamp || poof) return;
    setStamp(label);
    window.setTimeout(run, 1100);
  }

  const ahead = nextPlaces(place);
  function go(target: "today" | "tomorrow" | "nextWeek" | "later") {
    act(PLACE_LABEL[target], () => {
      if (place !== "past") {
        pushRecent({
          taskId: task.id,
          title: task.title,
          action: `Moved to ${PLACE_LABEL[target]}`,
          undo: { kind: "horizon", horizon: place },
        });
      }
      onMove(target);
    });
  }
  function placeAt(stageName: string): "today" | "tomorrow" | "nextWeek" | "later" | undefined {
    if (ahead.length >= 3) {
      if (stageName === "right-far") return ahead[2];
      if (stageName === "right-mid") return ahead[1];
      if (stageName === "right-near") return ahead[0];
      return ahead[0];
    }
    if (stageName === "right-far") return ahead[1] ?? ahead[0];
    return ahead[0];
  }
  // A short swipe left archives. A long swipe left deletes.
  // A right swipe walks the places further out. Today has three.
  const { dragX, dragging, stage, handlers } = useSwipeRow({
    disabled: isDone || poof || Boolean(stamp),
    allowRight: ahead.length > 0,
    zones: ahead.length >= 3 ? 3 : 2,
    onCommitChange,
    onSwipeLeft: () =>
      act("Archived", () => {
        pushRecent({ taskId: task.id, title: task.title, action: "Archived", undo: { kind: "reopen" } });
        onArchive();
      }),
    onSwipeLeftFar: () =>
      act("Deleted", () => {
        pushRecent({ taskId: task.id, title: task.title, action: "Deleted", undo: { kind: "reopen" } });
        onDrop();
      }),
    onSwipeRightNear: ahead[0] ? () => go(ahead[0]) : undefined,
    onSwipeRightMid: ahead.length >= 3 && ahead[1] ? () => go(ahead[1]) : undefined,
    onSwipeRightFar: () => {
      const target = placeAt("right-far");
      if (target) go(target);
    },
  });
  const rightPlace = ahead.length ? placeAt(stage) : undefined;
  const rightLabel = rightPlace ? PLACE_LABEL[rightPlace] : "";
  const leftDeletes = stage === "left-far";
  const swipeClass =
    stage === "right-far" && ahead.length >= 3 ? " armed furthest"
    : stage === "right-far" || stage === "right-mid" ? " armed later"
    : stage === "right-near" ? " armed tomorrow"
    : "";

  return (
    <li className={`task-row${isDone ? " done" : ""}${poof ? " poof" : ""}${stamp ? " stamped" : ""}`}>
      {poof && <DoneSparkles />}
      <div className="swipe-row">
        {/* Dragging the content right exposes the LEFT side of this
            background layer (and vice versa) -- so the snooze indicator,
            which arms on a rightward drag, lives in swipe-bg-left, and the
            complete indicator, which arms on a leftward drag, lives in
            swipe-bg-right. This is intentionally the reverse of where the
            gesture itself points. */}
        {!isDone && (
          <div className="swipe-bg">
            <div
              className={`swipe-bg-side swipe-bg-left swipe-action-snooze${swipeClass}`}
            >
              <SnoozeIcon />
              <span>{rightLabel}</span>
            </div>
            <div className={`swipe-bg-side swipe-bg-right ${leftDeletes ? "swipe-action-delete" : "swipe-action-archive"}${stage === "left" || leftDeletes ? " armed" : ""}`}>
              {leftDeletes ? <DropIcon /> : <ArchiveIcon />}
              <span>{leftDeletes ? "Delete" : "Archive"}</span>
            </div>
          </div>
        )}
        <div
          className="swipe-content"
          style={{
            transform: `translateX(${dragX}px)`,
            transition: dragging ? "none" : "transform 0.2s ease",
          }}
          {...handlers}
        >
          <div className="task-row-top">
            <button
              type="button"
              className={`done-toggle${isDone ? " is-done" : ""}`}
              onClick={isDone ? onUndo : done}
              aria-label={isDone ? "Mark not done" : "Mark done"}
              title={isDone ? "Undo" : "Done"}
            >
              <CheckIcon />
            </button>
            <div className="task-row-main">
              <button type="button" className="task-title" onClick={() => buckets && setDetailsOpen((open) => !open)}>
                {task.title}
              </button>
              {stamp && <span className="task-stamp">{stamp}</span>}
              <div className="task-meta">
                {showBucket && task.bucket && <span className="pill" style={{ borderColor: task.bucket.color ?? undefined }}>{task.bucket.name}</span>}
                {(task.attentionDate || task.hardDeadline) && (
                  <span className="pill deadline">{whenLabel(task)}</span>
                )}
                {task.importance === "high" && <span className="pill importance-high">Important</span>}
                {task.effort === "low" && <span className="pill">Low effort</span>}
                {task.effort === "medium" && <span className="pill">Medium effort</span>}
                {task.effort === "high" && <span className="pill">High effort</span>}
                {task.waitingOn && <span className="pill waiting">Waiting: {task.waitingOn}</span>}
                {task.estimateMinutes != null && <span className="pill">~{task.estimateMinutes}m</span>}
                {span && <span className="pill">{span}</span>}
                {task.notes && <span className="pill">Has notes</span>}
                {prepLabel(task) && <span className="pill">{prepLabel(task)}</span>}
              </div>
            </div>
          </div>
        </div>
      </div>
      {detailsOpen && buckets && (
        <TaskEditPanel
          task={task}
          buckets={buckets}
          onSaved={() => onDetailsSaved?.()}
          onClose={() => setDetailsOpen(false)}
          onDelete={onDrop}
        />
      )}
    </li>
  );
}

function hasClock(iso: string): boolean {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return false;
  return date.getHours() !== 0 || date.getMinutes() !== 0;
}

function clockLabel(iso: string): string {
  if (!hasClock(iso)) return "";
  return new Date(iso).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
}

function whenLabel(task: Task): string {
  const iso = task.attentionDate || task.hardDeadline;
  if (!iso) return "";
  const day = new Date(iso).toLocaleDateString([], { weekday: "short", month: "short", day: "numeric" });
  const time = clockLabel(iso);
  const text = time ? `${day} ${time}` : day;
  return task.attentionDate ? text : `Due ${text}`;
}
