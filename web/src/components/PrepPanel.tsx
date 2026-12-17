import { useCallback, useEffect, useRef, useState } from "react";
import { api } from "../api/client";
import type { PrepItem, PrepMode, Task, TaskPrep, TaskPrepState } from "../api/types";

interface Props {
  task: Task;
  /** Called with the task's notes as the server has them, so the edit panel does not save over the Prep line. */
  onNotes: (notes: string | null) => void;
  onBack: () => void;
}

const POLL_MS = 3000;

function ItemList({ items, numbered }: { items: PrepItem[]; numbered?: boolean }) {
  const List = numbered ? "ol" : "ul";
  return (
    <List className="prep-items">
      {items.map((item, i) => (
        <li key={i}>
          <strong>{item.title}</strong>
          {item.detail && <p>{item.detail}</p>}
          {item.url && (
            <a href={item.url} target="_blank" rel="noreferrer noopener">
              {new URL(item.url).hostname.replace(/^www\./, "")}
            </a>
          )}
        </li>
      ))}
    </List>
  );
}

function PrepBody({ prep }: { prep: TaskPrep }) {
  const r = prep.result;
  if (!r) return null;
  return (
    <div className="prep-body">
      <p className="prep-overview">{r.overview}</p>
      {r.options.length > 0 && (
        <section>
          <h4>Options</h4>
          <ItemList items={r.options} />
        </section>
      )}
      {r.steps.length > 0 && (
        <section>
          <h4>{prep.mode === "full" ? "Steps, start to finish" : "Next steps"}</h4>
          <ItemList items={r.steps} numbered />
        </section>
      )}
      {r.tips.length > 0 && (
        <section>
          <h4>Tips</h4>
          <ul className="prep-plain">{r.tips.map((t, i) => <li key={i}>{t}</li>)}</ul>
        </section>
      )}
      {r.links.length > 0 && (
        <section>
          <h4>Links</h4>
          <ul className="prep-plain">
            {r.links.map((l, i) => (
              <li key={i}>
                <a href={l.url} target="_blank" rel="noreferrer noopener">{l.title}</a>
              </li>
            ))}
          </ul>
        </section>
      )}
      {r.caveats.length > 0 && (
        <section className="prep-caveats">
          <h4>Check yourself</h4>
          <ul className="prep-plain">{r.caveats.map((c, i) => <li key={i}>{c}</li>)}</ul>
        </section>
      )}
      {r.questions.length > 0 && (
        <section>
          <h4>Would help to know</h4>
          <ul className="prep-plain">{r.questions.map((q, i) => <li key={i}>{q}</li>)}</ul>
          <p className="muted small">Add the answers above and run it again.</p>
        </section>
      )}
      <p className="muted small">Researched {new Date(prep.updatedAt).toLocaleString()}. Check details before you rely on them.</p>
    </div>
  );
}

export function PrepPanel({ task, onNotes, onBack }: Props) {
  const [state, setState] = useState<TaskPrepState | null>(null);
  const [mode, setMode] = useState<PrepMode>("short");
  const [context, setContext] = useState("");
  const [error, setError] = useState<string | null>(null);
  const timer = useRef<number | null>(null);
  const onNotesRef = useRef(onNotes);
  onNotesRef.current = onNotes;

  const apply = useCallback((next: TaskPrepState) => {
    setState(next);
    onNotesRef.current(next.notes);
  }, []);

  const load = useCallback(async () => {
    try {
      apply(await api.get<TaskPrepState>(`/tasks/${task.id}/prep`));
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not load Prep");
    }
  }, [apply, task.id]);

  useEffect(() => {
    void load().then(() => undefined);
  }, [load]);

  useEffect(() => {
    if (state && !context) {
      const saved = state[mode]?.context ?? state.short?.context ?? state.full?.context;
      if (saved) setContext(saved);
    }
    // Only fill the box once, from whatever was used last.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [state]);

  const running = state?.short?.status === "running" || state?.full?.status === "running";
  useEffect(() => {
    if (!running) return;
    timer.current = window.setTimeout(() => void load(), POLL_MS);
    return () => {
      if (timer.current) window.clearTimeout(timer.current);
    };
  }, [running, state, load]);

  async function start(which: PrepMode) {
    setMode(which);
    setError(null);
    try {
      apply(await api.post<TaskPrepState>(`/tasks/${task.id}/prep`, { mode: which, context: context.trim() || null }));
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not start Prep");
    }
  }

  const current = state?.[mode] ?? null;

  return (
    <div className="task-edit-panel prep-panel">
      <div className="prep-head">
        <button onClick={onBack}>Back</button>
        <h3>Prep: {task.title}</h3>
      </div>
      <div className="prep-tabs" role="tablist">
        <button role="tab" aria-selected={mode === "short"} className={mode === "short" ? "on" : ""} onClick={() => setMode("short")}>
          Quick help
        </button>
        <button role="tab" aria-selected={mode === "full"} className={mode === "full" ? "on" : ""} onClick={() => setMode("full")}>
          Full steps
        </button>
      </div>
      <label className="task-field-label">
        Anything that helps (optional)
        <input
          value={context}
          onChange={(e) => setContext(e.target.value)}
          placeholder="Your city or zip, insurer, budget…"
          maxLength={1000}
        />
      </label>
      {error && <p className="error">{error}</p>}
      {current?.status === "running" ? (
        <p className="muted">
          {mode === "full" ? "Researching every step. This can take a couple of minutes." : "Researching. This takes about a minute."}
        </p>
      ) : (
        <button type="submit" onClick={() => void start(mode)}>
          {current?.status === "done" ? "Run again" : mode === "full" ? "Research full steps" : "Get quick help"}
        </button>
      )}
      {current?.status === "failed" && <p className="error">{current.error ?? "Prep failed. Try again."}</p>}
      {current?.status === "done" && <PrepBody prep={current} />}
      {!current && (
        <p className="muted small">
          {mode === "full"
            ? "Looks it up on the web and lays out every step from start to finish."
            : "Looks it up on the web and comes back with a few options, next steps and links."}{" "}
          A one-line summary goes in the task's notes.
        </p>
      )}
    </div>
  );
}
