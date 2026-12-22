import { useState, type ReactElement } from "react";
import { loadConfig } from "./config";

export type SelectedPatient = { id: string; name: string } | null;
type Turn = { role: "user" | "agent"; text: string; error?: boolean };

// Tiny, safe markdown: headings, bullets, **bold**. Everything is rendered as text nodes (no innerHTML).
function Markdown({ text }: { text: string }) {
  const lines = text.split("\n");
  const out: ReactElement[] = [];
  let list: string[] = [];
  const flush = () => {
    if (list.length) out.push(<ul key={`ul${out.length}`}>{list.map((l, i) => <li key={i}>{inline(l)}</li>)}</ul>);
    list = [];
  };
  lines.forEach((raw, i) => {
    const l = raw.trimEnd();
    const bullet = l.match(/^\s*[-*]\s+(.*)$/);
    if (bullet) { list.push(bullet[1]); return; }
    flush();
    const h = l.match(/^#{1,4}\s+(.*)$/);
    if (h) out.push(<h4 key={i}>{inline(h[1])}</h4>);
    else if (l.trim()) out.push(<p key={i}>{inline(l)}</p>);
  });
  flush();
  return <div className="md">{out}</div>;
}
function inline(s: string) {
  return s.split(/(\*\*[^*]+\*\*)/g).map((part, i) =>
    part.startsWith("**") && part.endsWith("**") ? <strong key={i}>{part.slice(2, -2)}</strong> : <span key={i}>{part}</span>);
}

// Act 2: the clinician asks the clinical agent (deployed and governed by WSO2 Agent Manager) through the clinic API.
export function Assistant({ patient, getAccessToken }: { patient: SelectedPatient; getAccessToken: () => Promise<string> }) {
  const [turns, setTurns] = useState<Turn[]>([]);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [session] = useState(() => crypto.randomUUID());

  async function ask(message: string) {
    if (!message.trim() || busy) return;
    setTurns((t) => [...t, { role: "user", text: message }]);
    setInput(""); setBusy(true);
    try {
      const [{ apiBaseUrl }, token] = await Promise.all([loadConfig(), getAccessToken()]);
      const r = await fetch(new URL("/agent/chat", apiBaseUrl), {
        method: "POST",
        headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
        body: JSON.stringify({ message, sessionId: session, patientId: patient?.id }),
      });
      const body = await r.json().catch(() => ({}));
      if (!r.ok) throw new Error(body.message ?? `Assistant error (${r.status})`);
      setTurns((t) => [...t, { role: "agent", text: body.reply }]);
    } catch (e) {
      setTurns((t) => [...t, { role: "agent", text: String((e as Error).message ?? e), error: true }]);
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="card assistant" data-testid="assistant">
      <div className="card-head">
        <h2>Clinical assistant</h2>
        <span className="badge" title="Deployed and governed by WSO2 Agent Manager">Agent Manager</span>
      </div>
      <div className="quick">
        <button data-testid="summarize" disabled={!patient || busy} onClick={() => patient && ask(`Summarize the patient ${patient.name}.`)}>
          {patient ? `Summarize ${patient.name}` : "Select a patient to summarize"}
        </button>
      </div>
      <div className="turns" data-testid="turns">
        {turns.length === 0 && <p className="muted">Ask about a synthetic patient. Answers come from FHIR through the Agent Manager MCP proxy (read-only).</p>}
        {turns.map((t, i) => (
          <div key={i} className={`turn ${t.role}${t.error ? " error" : ""}`} data-testid={t.role === "agent" ? "agent-turn" : "user-turn"}>
            {t.role === "agent" ? <Markdown text={t.text} /> : <p>{t.text}</p>}
          </div>
        ))}
        {busy && <div className="turn agent thinking" data-testid="thinking">Thinking… (calling FHIR tools through Agent Manager)</div>}
      </div>
      <form className="ask" onSubmit={(e) => { e.preventDefault(); ask(input); }}>
        <input data-testid="ask-input" value={input} onChange={(e) => setInput(e.target.value)} placeholder="Ask the assistant…" disabled={busy} />
        <button type="submit" data-testid="ask-send" disabled={busy || !input.trim()}>Send</button>
      </form>
    </section>
  );
}
