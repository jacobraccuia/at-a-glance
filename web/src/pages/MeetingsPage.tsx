import { useCallback, useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { api } from "../api/client";
import type { Bucket } from "../api/types";

interface Connection {
  id: string;
  provider: string;
  mode: string;
  paused: boolean;
  health: string;
  processingEnabled: boolean;
  hasApiKey: boolean;
  hasWebhookSecret: boolean;
  webhookUrl?: string;
  lastEventAt?: string | null;
  lastSuccessAt?: string | null;
  legacyWriterRetired: boolean;
  /** Bucket for tasks this integration creates. Null means Work. */
  defaultBucketId?: string | null;
  /** Days from the day a task is added to its deadline. Null means no deadline. */
  defaultDueDays?: number | null;
}

const DUE_CHOICES: { days: number | null; label: string }[] = [
  { days: null, label: "None" },
  { days: 0, label: "Same day" },
  { days: 1, label: "Next day" },
  { days: 3, label: "In 3 days" },
  { days: 7, label: "In a week" },
  { days: 14, label: "In 2 weeks" },
];

const PROVIDER_LABEL: Record<string, string> = { krisp: "Krisp", gmail: "Gmail", slack: "Slack" };

/** Where tasks from one integration land, and their deadline. */
function IntegrationDefaults({
  connection,
  buckets,
  onChange,
}: {
  connection: Connection;
  buckets: Bucket[];
  onChange: (data: { defaultBucketId?: string | null; defaultDueDays?: number | null }) => void;
}) {
  const others = buckets.filter((b) => b.name.trim().toLowerCase() !== "work");
  const bucketId = connection.defaultBucketId && others.some((b) => b.id === connection.defaultBucketId) ? connection.defaultBucketId : "";
  const due = connection.defaultDueDays ?? null;
  const custom = due !== null && !DUE_CHOICES.some((c) => c.days === due);
  return (
    <div className="task-details-fields">
      <label>
        Bucket
        <select value={bucketId} onChange={(e) => onChange({ defaultBucketId: e.target.value || null })}>
          <option value="">Work</option>
          {others.map((b) => (
            <option key={b.id} value={b.id}>
              {b.name}
            </option>
          ))}
        </select>
      </label>
      <label>
        Deadline
        <select
          value={due === null ? "" : String(due)}
          onChange={(e) => onChange({ defaultDueDays: e.target.value === "" ? null : Number(e.target.value) })}
        >
          {DUE_CHOICES.map((c) => (
            <option key={c.label} value={c.days === null ? "" : String(c.days)}>
              {c.label}
            </option>
          ))}
          {custom && <option value={String(due)}>In {due} days</option>}
        </select>
      </label>
      <p className="muted small">New tasks from here go to this bucket. The deadline counts from the day the task is added.</p>
    </div>
  );
}

interface CreateConnection {
  id: string;
  webhookUrl: string;
  webhookHeader: string;
  webhookSecret: string;
}

interface Candidate {
  id: string;
  group: string;
  status: string;
  reviewState: string;
  publicationOutcome: string;
  publishedPreview: { title: string; nextStep: string | null; contact: string | null };
  evidence: { quote?: string | null; reason?: string | null; speaker?: string | null; people?: string[] } | null;
  startedAt?: string | null;
  provider?: string | null;
  ownerName?: string | null;
  mine?: boolean;
  ownershipNote?: string | null;
  processingState: string;
}

interface Notice {
  id: string;
  title: string;
  kind: string;
}

function namedPerson(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const trimmed = raw.replace(/\{\{|\}\}/g, "").trim();
  if (!trimmed || /^speaker\s*\d+$/i.test(trimmed)) return null;
  return trimmed;
}

function namedPeople(names: string[] | undefined): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const raw of names ?? []) {
    const name = namedPerson(raw);
    if (!name || seen.has(name.toLowerCase())) continue;
    seen.add(name.toLowerCase());
    out.push(name);
  }
  return out;
}

function namesMatch(a: string, b: string): boolean {
  const left = a.toLowerCase();
  const right = b.toLowerCase();
  return left === right || left.includes(right) || right.includes(left);
}

/** Nothing for your own items. A line only when it's someone else's, or someone else said it. */
function followUpFor(candidate: Candidate): string | null {
  const who = namedPerson(candidate.ownerName);
  const said = namedPerson(candidate.evidence?.speaker);
  if (candidate.mine !== false || !who) return said ? `Said by ${said}` : null;
  const lead = `For ${who}`;
  if (said && !namesMatch(said, who)) return `${lead} · said by ${said}`;
  return lead;
}

function statusLine(krisp: Connection): string {
  if (krisp.paused) return "Paused. Nothing new will draft until you resume.";
  if (krisp.health === "credential_failed") return "Krisp rejected the key. Paste a new read-only key.";
  if (krisp.health === "read_failed") return "Krisp meetings could not be read. Taskr stopped retrying.";
  if (!krisp.hasApiKey) return "Connected. Add your Krisp API key next.";
  if (!krisp.processingEnabled || krisp.mode === "off") {
    return "Ready. Start drafting when you want Taskr to read meetings.";
  }
  if (!krisp.lastEventAt) return "Key saved. No meeting from Krisp yet.";
  const then = new Date(krisp.lastEventAt).getTime();
  const sec = Number.isFinite(then) ? Math.max(0, Math.round((Date.now() - then) / 1000)) : 0;
  const when = sec < 60 ? "just now" : sec < 3600 ? `${Math.round(sec / 60)} min ago` : sec < 86400 ? `${Math.round(sec / 3600)} hr ago` : `${Math.round(sec / 86400)} d ago`;
  if (krisp.mode === "live") return `Last Krisp meeting, ${when}.`;
  return `Last Krisp meeting, ${when}. Nothing becomes a task until you approve it.`;
}

export function MeetingsPage() {
  const [connections, setConnections] = useState<Connection[]>([]);
  const [inboxes, setInboxes] = useState<Connection[]>([]);
  const [buckets, setBuckets] = useState<Bucket[]>([]);
  const [candidates, setCandidates] = useState<Candidate[]>([]);
  const [notices, setNotices] = useState<Notice[]>([]);
  const [secretOnce, setSecretOnce] = useState<CreateConnection | null>(null);
  const [apiKey, setApiKey] = useState("");
  const [savingKey, setSavingKey] = useState(false);
  const [starting, setStarting] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    const [conn, cands, noteRows, bucketRows] = await Promise.all([
      api.get<Connection[]>("/integrations"),
      api.get<Candidate[]>("/integrations/candidates"),
      api.get<Notice[]>("/integrations/notices"),
      api.get<Bucket[]>("/buckets"),
    ]);
    setConnections(conn.filter((row) => row.provider === "krisp"));
    setInboxes(conn.filter((row) => row.provider !== "krisp" && row.health !== "disconnected"));
    setBuckets(bucketRows.filter((b) => !b.archivedAt).sort((a, b) => a.sortOrder - b.sortOrder));
    setCandidates(cands);
    setNotices(noteRows);
  }, []);

  useEffect(() => {
    refresh().catch((err) => setError(err instanceof Error ? err.message : "Could not load integrations"));
  }, [refresh]);

  const krisp = connections[0];
  const draftingArmed = !!krisp && krisp.hasApiKey && krisp.processingEnabled && krisp.mode !== "off";

  async function connect() {
    setError(null);
    try {
      const created = await api.post<CreateConnection>("/integrations/krisp", {});
      setSecretOnce(created);
      setMessage("Copy the webhook secret now. It is shown once.");
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not create connection");
    }
  }

  async function saveKey() {
    if (!krisp) return;
    setError(null);
    setMessage(null);
    setSavingKey(true);
    try {
      await api.post(`/integrations/${krisp.id}/api-key`, { apiKey });
      setApiKey("");
      await refresh();
      setMessage("Key saved.");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not save API key");
    } finally {
      setSavingKey(false);
    }
  }

  async function startDrafting() {
    if (!krisp) return;
    setError(null);
    setMessage(null);
    setStarting(true);
    try {
      await api.patch(`/integrations/${krisp.id}`, { processingEnabled: true, mode: "shadow" });
      await refresh();
      setMessage("Drafting on. New meetings show up under Follow-ups.");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not start drafting");
    } finally {
      setStarting(false);
    }
  }

  async function patch(data: Record<string, unknown>, id = krisp?.id) {
    if (!id) return;
    setError(null);
    try {
      await api.patch(`/integrations/${id}`, data);
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not update connection");
    }
  }

  async function decide(id: string, action: string) {
    setError(null);
    // Every choice takes the card off the list, so drop it now and put just that card back if the server says no.
    const index = candidates.findIndex((row) => row.id === id);
    const removed = candidates[index];
    if (!removed) return;
    setCandidates((rows) => rows.filter((row) => row.id !== id));
    try {
      await api.post(`/integrations/candidates/${id}/decide`, { action });
    } catch (err) {
      setCandidates((rows) => (rows.some((row) => row.id === id) ? rows : [...rows.slice(0, index), removed, ...rows.slice(index)]));
      setError(err instanceof Error ? err.message : "Could not save decision");
    }
  }

  return (
    <div className="page settings-page">
      <p className="brand-mark">
        <Link to="/account">Account</Link>
      </p>
      <h1>Integrations</h1>
      <p className="muted small">Turn meeting follow-ups into tasks you review first.</p>
      {error && <p className="muted small">{error}</p>}
      {message && <p className="muted small">{message}</p>}

      <section className="account-block">
        <h2>Krisp</h2>
        {!krisp && (
          <button type="button" onClick={connect}>
            Connect Krisp
          </button>
        )}
        {krisp && (
          <>
            <p className="muted small">{statusLine(krisp)}</p>
            {secretOnce && (
              <>
                <p className="muted small">In Krisp → Integrations → Webhook, paste this URL and secret.</p>
                <code className="small">{secretOnce.webhookUrl}</code>
                <p className="muted small">Header: Authorization · value: Bearer &lt;secret&gt;</p>
                <p className="muted small">
                  Secret (copy now — shown once): <code>{secretOnce.webhookSecret}</code>
                </p>
              </>
            )}
            {!secretOnce && !krisp.hasApiKey && krisp.webhookUrl && (
              <>
                <p className="muted small">Webhook URL</p>
                <code className="small">{krisp.webhookUrl}</code>
                <p className="muted small">Header: Authorization · Bearer &lt;secret&gt;</p>
              </>
            )}
            {!krisp.hasApiKey && (
              <>
                <label className="muted small">
                  Krisp read-only API key
                  <input value={apiKey} onChange={(e) => setApiKey(e.target.value)} type="password" autoComplete="off" />
                </label>
                <button type="button" onClick={saveKey} disabled={savingKey || !apiKey.trim()}>
                  {savingKey ? "Saving…" : "Save API key"}
                </button>
              </>
            )}
            <div className="focus-row">
              {!draftingArmed ? (
                <button type="button" onClick={startDrafting} disabled={starting || !krisp.hasApiKey}>
                  {starting ? "Starting…" : "Start drafting from Krisp"}
                </button>
              ) : (
                <button type="button" onClick={() => patch({ paused: !krisp.paused })}>
                  {krisp.paused ? "Resume drafting" : "Pause drafting"}
                </button>
              )}
              <button type="button" onClick={() => api.post(`/integrations/${krisp.id}/discover`, {}).then(refresh)}>
                Scan past meetings
              </button>
              <button type="button" onClick={() => api.post(`/integrations/${krisp.id}/disconnect`, {}).then(refresh)}>
                Disconnect Krisp
              </button>
            </div>
            <IntegrationDefaults connection={krisp} buckets={buckets} onChange={(data) => patch(data, krisp.id)} />
          </>
        )}
      </section>

      {inboxes.map((inbox) => (
        <section className="account-block" key={inbox.id}>
          <h2>{PROVIDER_LABEL[inbox.provider] ?? inbox.provider}</h2>
          <IntegrationDefaults connection={inbox} buckets={buckets} onChange={(data) => patch(data, inbox.id)} />
        </section>
      ))}

      <section className="account-block">
        <h2>Notices</h2>
        {notices.length === 0 && <p className="muted small">None.</p>}
        <ul className="memory-list">
          {notices.map((notice) => (
            <li key={notice.id}>
              <span>{notice.title}</span>
              <button type="button" onClick={() => api.post(`/integrations/notices/${notice.id}/seen`, {}).then(refresh)}>
                Seen
              </button>
            </li>
          ))}
        </ul>
      </section>

      <section className="account-block">
        <h2>Follow-ups to review</h2>
        {candidates.length === 0 && <p className="muted small">None yet. After a Krisp meeting, drafts show up here.</p>}
        <ul className="memory-list">
          {candidates.map((candidate) => (
            <li key={candidate.id}>
              <span>
                <strong>{candidate.publishedPreview.title}</strong>
                {followUpFor(candidate) ? <p className="small">{followUpFor(candidate)}</p> : null}
                {candidate.startedAt ? (
                  <p className="muted small">
                    {(candidate.provider === "gmail" ? "Gmail" : candidate.provider === "slack" ? "Slack" : "Krisp")} · {new Date(candidate.startedAt).toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric" })}
                  </p>
                ) : null}
                {namedPeople(candidate.evidence?.people).length > 0 ? (
                  <p className="muted small">With {namedPeople(candidate.evidence?.people).join(", ")}</p>
                ) : null}
                {candidate.ownershipNote ? <p className="muted small">{candidate.ownershipNote}</p> : null}
                {candidate.publishedPreview.nextStep ? (
                  <p className="muted small">{candidate.publishedPreview.nextStep}</p>
                ) : null}
                {candidate.evidence?.quote ? <p className="muted small">{candidate.evidence.quote}</p> : null}
              </span>
              <span className="focus-row">
                <button type="button" className="review-action review-action--add" onClick={() => decide(candidate.id, "publish")}>
                  Add to tasks
                </button>
                <button type="button" className="review-action review-action--completed" onClick={() => decide(candidate.id, "complete")}>
                  Completed
                </button>
                <button type="button" className="review-action review-action--keep-private" onClick={() => decide(candidate.id, "keep_restricted")}>
                  Keep private
                </button>
                <button type="button" className="review-action review-action--dismiss" onClick={() => decide(candidate.id, "dismiss")}>
                  Dismiss
                </button>
              </span>
            </li>
          ))}
        </ul>
      </section>

      <MeetingNotes />
    </div>
  );
}

interface MeetingNotesEntry {
  sourceId: string;
  provider: string;
  title: string | null;
  startedAt: string | null;
  notes: string[];
}

/** What was said in recent meetings that is worth remembering but is not a task. Read only. */
function MeetingNotes() {
  const [entries, setEntries] = useState<MeetingNotesEntry[]>([]);
  useEffect(() => {
    api
      .get<MeetingNotesEntry[]>("/integrations/meeting-notes")
      .then(setEntries)
      .catch(() => setEntries([]));
  }, []);
  if (entries.length === 0) return null;
  return (
    <section className="account-block">
      <h2>Meeting notes</h2>
      <p className="muted small">Decisions, ideas, and things mentioned that are not tasks for you.</p>
      {entries.map((entry) => (
        <details key={entry.sourceId}>
          <summary>
            {entry.title ?? PROVIDER_LABEL[entry.provider] ?? "Meeting"}
            {entry.startedAt
              ? ` · ${new Date(entry.startedAt).toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric" })}`
              : ""}
          </summary>
          <ul className="small">
            {entry.notes.map((note, index) => (
              <li key={index}>{note}</li>
            ))}
          </ul>
        </details>
      ))}
    </section>
  );
}
