import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { ThunderIDProvider } from "@thunderid/react";
import App from "./App";
import { loadConfig } from "./config";
import "./index.css";

const config = await loadConfig();

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    {/* Authorization code + PKCE against standalone ThunderID 1.1.2 (trust domain 1).
        resource (RFC 8707) makes the access token's audience the clinic API, so it carries patients:read etc. */}
    <ThunderIDProvider
      baseUrl={config.baseUrl}
      clientId={config.clientId}
      scopes={config.scopes}
      afterSignInUrl={window.location.origin + "/"}
      afterSignOutUrl={window.location.origin + "/"}
      signInOptions={{ resource: config.resource }}
      tokenRequest={{ params: { resource: config.resource } }}
    >
      <App />
    </ThunderIDProvider>
  </StrictMode>,
);
