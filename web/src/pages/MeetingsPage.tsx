import { useCallback, useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { api } from "../api/client";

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
  evidence: { quote?: string | null; reason?: string | null } | null;
  processingState: string;
}

interface Notice {
  id: string;
  title: string;
  kind: string;
}

export function MeetingsPage() {
  const [connections, setConnections] = useState<Connection[]>([]);
  const [candidates, setCandidates] = useState<Candidate[]>([]);
  const [notices, setNotices] = useState<Notice[]>([]);
  const [secretOnce, setSecretOnce] = useState<CreateConnection | null>(null);
  const [apiKey, setApiKey] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    const [conn, cands, noteRows] = await Promise.all([
      api.get<Connection[]>("/integrations"),
      api.get<Candidate[]>("/integrations/candidates"),
      api.get<Notice[]>("/integrations/notices"),
    ]);
    setConnections(conn.filter((row) => row.provider === "krisp"));
    setCandidates(cands);
    setNotices(noteRows);
  }, []);

  useEffect(() => {
    refresh().catch((err) => setError(err instanceof Error ? err.message : "Could not load integrations"));
  }, [refresh]);

  const krisp = connections[0];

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
    try {
      await api.post(`/integrations/${krisp.id}/api-key`, { apiKey });
      setApiKey("");
      setMessage("Krisp API key saved.");
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not save API key");
    }
  }

  async function patch(data: Record<string, unknown>) {
    if (!krisp) return;
    setError(null);
    try {
      await api.patch(`/integrations/${krisp.id}`, data);
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not update connection");
    }
  }

  async function decide(id: string, action: string) {
    setError(null);
    try {
      await api.post(`/integrations/candidates/${id}/decide`, { action });
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not save decision");
    }
  }

  return (
    <div className="page settings-page">
      <p className="brand-mark">
        <Link to="/account">Account</Link>
      </p>
      <h1>Integrations</h1>
      <p className="muted small">Connect Krisp. Review publishes a useful task without opening the transcript to Talk.</p>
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
            <p className="muted small">
              Mode: {krisp.mode}. Health: {krisp.health}. Processing: {krisp.processingEnabled ? "on" : "off"}.
            </p>
            <p className="muted small">Webhook URL</p>
            <code className="small">{krisp.webhookUrl}</code>
            <p className="muted small">Header: Authorization — Bearer &lt;secret&gt;</p>
            {secretOnce && (
              <p className="muted small">
                Secret (once): <code>{secretOnce.webhookSecret}</code>
              </p>
            )}
            <div className="focus-row">
              <button type="button" onClick={() => patch({ processingEnabled: true })}>
                Enable processing
              </button>
              <button type="button" onClick={() => patch({ mode: "shadow" })}>
                Shadow
              </button>
              <button
                type="button"
                onClick={() => patch({ legacyWriterRetired: true, mode: "live" })}
                disabled={!krisp.legacyWriterRetired && krisp.mode === "live"}
              >
                Live after cutover
              </button>
              <button type="button" onClick={() => patch({ paused: !krisp.paused })}>
                {krisp.paused ? "Resume" : "Pause"}
              </button>
            </div>
            <label className="muted small">
              Read-only API key
              <input value={apiKey} onChange={(e) => setApiKey(e.target.value)} type="password" />
            </label>
            <button type="button" onClick={saveKey} disabled={!apiKey.trim()}>
              Save API key
            </button>
            <button type="button" onClick={() => api.post(`/integrations/${krisp.id}/discover`, {}).then(refresh)}>
              Discover meetings
            </button>
            <button type="button" onClick={() => api.post(`/integrations/${krisp.id}/disconnect`, {}).then(refresh)}>
              Disconnect
            </button>
          </>
        )}
      </section>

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
        <h2>Review</h2>
        {candidates.length === 0 && <p className="muted small">No candidates yet.</p>}
        <ul className="memory-list">
          {candidates.map((candidate) => (
            <li key={candidate.id}>
              <span>
                <strong>{candidate.publishedPreview.title}</strong>
                <em>
                  {" "}
                  ({candidate.group}/{candidate.publicationOutcome})
                </em>
                {candidate.evidence?.quote ? <p className="muted small">Evidence: {candidate.evidence.quote}</p> : null}
              </span>
              <span className="focus-row">
                <button type="button" onClick={() => decide(candidate.id, "publish")}>
                  Publish
                </button>
                <button type="button" onClick={() => decide(candidate.id, "keep_restricted")}>
                  Keep
                </button>
                <button type="button" onClick={() => decide(candidate.id, "dismiss")}>
                  Dismiss
                </button>
              </span>
            </li>
          ))}
        </ul>
      </section>
    </div>
  );
}
