import { SignedIn, SignedOut, SignInButton, SignOutButton, useThunderID } from "@thunderid/react";
import { useEffect, useState } from "react";

type Claims = { sub?: string; name?: string; username?: string; roles?: string[]; scope?: string; aud?: string | string[]; iss?: string; exp?: number };

function decode(token: string): Claims {
  const p = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
  return JSON.parse(decodeURIComponent(atob(p).split("").map((c) => "%" + c.charCodeAt(0).toString(16).padStart(2, "0")).join("")));
}

function Shell() {
  const { getAccessToken } = useThunderID();
  const [claims, setClaims] = useState<Claims | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    getAccessToken().then((t) => setClaims(decode(t)), (e) => setError(String(e)));
  }, [getAccessToken]);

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
        <section className="card">
          <h2>Patients</h2>
          <p className="muted">The patient list (Synthea, synthetic data only) arrives in Phase 2.</p>
        </section>
        <section className="card">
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
