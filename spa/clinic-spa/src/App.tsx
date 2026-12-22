import { SignedIn, SignedOut, SignInButton, SignOutButton, useThunderID } from "@thunderid/react";
import { useEffect, useState } from "react";
import { loadConfig } from "./config";
import { Assistant, type SelectedPatient } from "./Assistant";

type Claims = { sub?: string; name?: string; username?: string; roles?: string[]; scope?: string; aud?: string | string[]; iss?: string; exp?: number };

function decode(token: string): Claims {
  const p = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
  return JSON.parse(decodeURIComponent(atob(p).split("").map((c) => "%" + c.charCodeAt(0).toString(16).padStart(2, "0")).join("")));
}

type Patient = { id: string; name: string; gender?: string; birthDate?: string; mrn?: string; personnummer?: string };

// Patient list via the clinic FHIR facade (ThunderID token, patients:read). The browser never talks to HAPI.
function Patients({ getAccessToken, selected, onSelect }: { getAccessToken: () => Promise<string>; selected: SelectedPatient; onSelect: (p: SelectedPatient) => void }) {
  const [patients, setPatients] = useState<Patient[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [query, setQuery] = useState("");

  useEffect(() => {
    const ctl = new AbortController();
    const t = setTimeout(async () => {
      try {
        const [{ apiBaseUrl }, token] = await Promise.all([loadConfig(), getAccessToken()]);
        const url = new URL("/patients", apiBaseUrl);
        if (query.trim()) url.searchParams.set("name", query.trim());
        const r = await fetch(url, { headers: { Authorization: `Bearer ${token}` }, signal: ctl.signal });
        if (!r.ok) throw new Error(r.status === 401 || r.status === 403 ? `Not allowed (${r.status})` : `Patient search failed (${r.status})`);
        setPatients(await r.json()); setError(null);
      } catch (e) {
        if (!ctl.signal.aborted) setError(String((e as Error).message ?? e));
      }
    }, query ? 250 : 0);
    return () => { clearTimeout(t); ctl.abort(); };
  }, [getAccessToken, query]);

  return (
    <section className="card patients">
      <div className="card-head">
        <h2>Patients {patients && <span className="count" data-testid="patient-count">{patients.length}</span>}</h2>
        <input type="search" placeholder="Search by name" value={query} onChange={(e) => setQuery(e.target.value)} aria-label="Search patients" />
      </div>
      {error && <p className="error" data-testid="patients-error">{error}</p>}
      {!patients && !error && <p className="muted">Loading…</p>}
      {patients && (
        <div className="table-wrap">
          <table data-testid="patient-table">
            <thead><tr><th>Name</th><th>Born</th><th>Sex</th><th>MRN</th><th>Personnummer</th></tr></thead>
            <tbody>
              {patients.map((p) => (
                <tr key={p.id} className={selected?.id === p.id ? "selected" : ""} onClick={() => onSelect({ id: p.id, name: p.name })} data-testid="patient-row">
                  <td>{p.name}</td><td>{p.birthDate ?? "—"}</td><td>{p.gender ?? "—"}</td>
                  <td className="mono">{p.mrn ?? "—"}</td><td className="mono">{p.personnummer ?? "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <p className="muted small">Synthetic patients (Synthea). Personnummer are Skatteverket test numbers.</p>
    </section>
  );
}

function Shell() {
  const { getAccessToken } = useThunderID();
  const [claims, setClaims] = useState<Claims | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    getAccessToken().then((t) => setClaims(decode(t)), (e) => setError(String(e)));
  }, [getAccessToken]);

  const [selected, setSelected] = useState<SelectedPatient>(null);
  const scopes = (claims?.scope ?? "").split(" ").filter((s) => s.includes(":"));
  return (
    <div className="shell">
      <header>
        <div className="brand">🩺 Clinic</div>
        <div className="who">
          <span data-testid="signed-in-user">{claims?.name ?? claims?.username ?? "…"}</span>
          <SignOutButton />
        </div>
      </header>
      <main>
        <Patients getAccessToken={getAccessToken} selected={selected} onSelect={setSelected} />
        <div className="side">
        <Assistant patient={selected} getAccessToken={getAccessToken} />
        <section className="card" data-testid="access-card">
          <h2>Your access</h2>
          {error && <p className="error">{error}</p>}
          <dl>
            <dt>Signed in as</dt><dd>{claims?.username ?? "…"}</dd>
            <dt>Roles</dt><dd>{claims?.roles?.join(", ") || "—"}</dd>
            <dt>API permissions</dt><dd data-testid="scopes">{scopes.join(", ") || "—"}</dd>
            <dt>Audience</dt><dd>{Array.isArray(claims?.aud) ? claims?.aud.join(", ") : claims?.aud ?? "—"}</dd>
            <dt>Issuer</dt><dd>{claims?.iss ?? "—"}</dd>
          </dl>
        </section>
        </div>
      </main>
      <footer>Demo · synthetic data only · identity by ThunderID</footer>
    </div>
  );
}

export default function App() {
  return (
    <>
      <SignedIn>
        <Shell />
      </SignedIn>
      <SignedOut>
        <div className="landing">
          <h1>🩺 Clinic</h1>
          <p className="muted">Clinical decision support demo · synthetic patients only</p>
          <SignInButton />
        </div>
      </SignedOut>
    </>
  );
}
