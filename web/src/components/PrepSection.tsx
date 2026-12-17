import { useCallback, useEffect, useRef, useState } from "react";
import { api } from "../api/client";
import type { PrepItem, PrepMode, TaskPrep, TaskPrepState } from "../api/types";

interface Props {
  taskId: string;
  /** Save anything typed before Prep reads the task. Returns false if that failed. */
  beforeStart: () => Promise<boolean>;
  /** The task's notes as the server has them, so Save does not write over the Prep line. */
  onNotes: (notes: string | null) => void;
  /** A step became its own task, so the lists should reload. */
  onTaskAdded: () => void;
}

const POLL_MS = 3000;

function host(url: string): string {
  try {
    return new URL(url).hostname.replace(/^www\./, "");
  } catch {
    return url;
  }
}

function Item({ item, action }: { item: PrepItem; action?: React.ReactNode }) {
  return (
    <li>
      <div className="prep-item-head">
        <strong>{item.title}</strong>
        {action}
      </div>
      {item.detail && <p>{item.detail}</p>}
      {item.url && (
        <a href={item.url} target="_blank" rel="noreferrer noopener">
          {host(item.url)}
        </a>
      )}
    </li>
  );
}

/** Prep inside the task: one tap starts it, it runs on the server, and the answer shows up here. */
export function PrepSection({ taskId, beforeStart, onNotes, onTaskAdded }: Props) {
  const [state, setState] = useState<TaskPrepState | null>(null);
  const [mode, setMode] = useState<PrepMode>("short");
  const [context, setContext] = useState("");
  const [showDetails, setShowDetails] = useState(false);
  const [showMore, setShowMore] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const filled = useRef(false);
  const onNotesRef = useRef(onNotes);
  onNotesRef.current = onNotes;

  const lastStatus = useRef<string>("");

  const apply = useCallback((next: TaskPrepState) => {
    setState(next);
    // Pick up the new notes line only when a run just finished, so polling never wipes typing.
    const status = `${next.short?.status ?? ""}/${next.full?.status ?? ""}`;
    const finished = lastStatus.current.includes("running") && !status.includes("running");
    if (finished) onNotesRef.current(next.notes);
    lastStatus.current = status;
    if (!filled.current) {
      filled.current = true;
      const saved = next.short?.context ?? next.full?.context;
      if (saved) setContext(saved);
      if (!next.short && next.full) setMode("full");
    }
  }, []);

  const load = useCallback(async () => {
    try {
      apply(await api.get<TaskPrepState>(`/tasks/${taskId}/prep`));
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not load Prep");
    }
  }, [apply, taskId]);

  useEffect(() => {
    void load();
  }, [load]);

  const running = state?.short?.status === "running" || state?.full?.status === "running";
  useEffect(() => {
    if (!running) return;
    const id = window.setTimeout(() => void load(), POLL_MS);
    return () => window.clearTimeout(id);
  }, [running, state, load]);

  async function start(which: PrepMode) {
    setMode(which);
    setError(null);
    if (!(await beforeStart())) return;
    try {
      apply(await api.post<TaskPrepState>(`/tasks/${taskId}/prep`, { mode: which, context: context.trim() || null }));
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not start Prep");
    }
  }

  async function addStep(index: number) {
    try {
      apply(await api.post<TaskPrepState>(`/tasks/${taskId}/prep/steps`, { mode, index }));
      onTaskAdded();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not add that step");
    }
  }

  const current: TaskPrep | null = state?.[mode] ?? null;
  const other: PrepMode = mode === "short" ? "full" : "short";
  const r = current?.status === "done" ? current.result : null;
  const added = new Set(r?.added ?? []);

  return (
    <section className="prep-inline" aria-label="Prep">
      <div className="prep-inline-head">
        <span className="task-field-label">Prep</span>
        {(state?.short || state?.full) && (
          <div className="prep-tabs" role="tablist">
            <button role="tab" aria-selected={mode === "short"} className={mode === "short" ? "on" : ""} onClick={() => setMode("short")}>
              Quick
            </button>
            <button role="tab" aria-selected={mode === "full"} className={mode === "full" ? "on" : ""} onClick={() => setMode("full")}>
              Full steps
            </button>
          </div>
        )}
      </div>

      {!current && (
        <>
          <div className="prep-start">
            <button onClick={() => void start("short")}>Quick help</button>
            <button onClick={() => void start("full")}>Full steps</button>
            {!showDetails && (
              <button className="link-button" onClick={() => setShowDetails(true)}>
                + details
              </button>
            )}
          </div>
          <p className="muted small">Researches this on the web. It keeps going if you close the task.</p>
        </>
      )}

      {(showDetails || (r && r.questions.length > 0)) && (
        <input
          className="prep-context"
          value={context}
          onChange={(e) => setContext(e.target.value)}
          placeholder="Optional: zip code, insurer, budget…"
          maxLength={1000}
          aria-label="Details for Prep"
        />
      )}

      {error && <p className="error">{error}</p>}

      {current?.status === "running" && (
        <p className="muted small">
          Researching{mode === "full" ? " every step" : ""}. You can close this. It shows up here and in the notes when it's done.
        </p>
      )}
      {current?.status === "failed" && (
        <p className="error">
          {current.error ?? "Prep failed."} <button className="link-button" onClick={() => void start(mode)}>Try again</button>
        </p>
      )}

      {r && (
        <div className="prep-body">
          <p className="prep-overview">{r.overview}</p>
          {r.steps.length > 0 && (
            <ol className="prep-items">
              {r.steps.map((step, i) => (
                <Item
                  key={i}
                  item={step}
                  action={
                    <button
                      className="link-button"
                      disabled={added.has(i)}
                      onClick={() => void addStep(i)}
                      title="Add this step as its own task"
                    >
                      {added.has(i) ? "Added" : "+ Task"}
                    </button>
                  }
                />
              ))}
            </ol>
          )}
          {r.caveats.length > 0 && (
            <div className="prep-caveats">
              <ul className="prep-plain">{r.caveats.map((c, i) => <li key={i}>{c}</li>)}</ul>
            </div>
          )}
          {(r.options.length > 0 || r.tips.length > 0 || r.links.length > 0) && (
            <button className="link-button" onClick={() => setShowMore((v) => !v)}>
              {showMore ? "Less" : `More: ${[r.options.length && "options", r.tips.length && "tips", r.links.length && "links"].filter(Boolean).join(", ")}`}
            </button>
          )}
          {showMore && (
            <>
              {r.options.length > 0 && (
                <ul className="prep-items">{r.options.map((o, i) => <Item key={i} item={o} />)}</ul>
              )}
              {r.tips.length > 0 && <ul className="prep-plain">{r.tips.map((t, i) => <li key={i}>{t}</li>)}</ul>}
              {r.links.length > 0 && (
                <ul className="prep-plain">
                  {r.links.map((l, i) => (
                    <li key={i}>
                      <a href={l.url} target="_blank" rel="noreferrer noopener">{l.title}</a>
                    </li>
                  ))}
                </ul>
              )}
            </>
          )}
          {r.questions.length > 0 && <p className="muted small">Would help: {r.questions.join(" ")}</p>}
          <div className="prep-start">
            <button className="link-button" onClick={() => void start(mode)}>Run again</button>
            {!state?.[other] && (
              <button className="link-button" onClick={() => void start(other)}>
                {other === "full" ? "Get full steps" : "Get quick help"}
              </button>
            )}
          </div>
        </div>
      )}
    </section>
  );
}
