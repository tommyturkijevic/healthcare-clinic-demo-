# demorun: recorded walkthrough

A Playwright script that drives the clinic demo **in a visible Chrome window at viewing speed**, with on-screen
notes that explain each feature. Start your screen recording, then:

```bash
demorun/run.sh                       # checks the stack, starts the SPA if needed, runs the walkthrough
DEMO_SPEED=1.3 demorun/run.sh        # slower (1 = normal, 0.7 = faster)
DEMO_SKIP_CONSOLE=1 demorun/run.sh   # only the clinic app (Acts 1-2), no Agent Manager tour
DEMO_HOLD=20 demorun/run.sh          # keep the window open 20 s at the end
DEMO_WINDOW=maximized demorun/run.sh # maximized window with tabs and address bar (default: fullscreen)
DEMO_WINDOW=fixed demorun/run.sh     # 1440×960 window at the top-left (the earlier layout)
DEMO_SCALE=2 demorun/run.sh          # normal Mac size (default 1: pages laid out twice as wide)
DEMO_START_HOLD=0 demorun/run.sh     # no still seconds on the title card (default 7)
```

Uses the installed Google Chrome (no browser download). By default Chrome opens **full screen** (macOS: its own
Space, no tabs or address bar); pages fill the screen. Record that Space, or use `DEMO_WINDOW=maximized`.
Credentials come from `../.env` (Dr. Lind) and are only typed into password fields; Agent Manager uses its dev
default `admin`/`admin`. Takes about 5–6 minutes; agent turns vary (typically 10–40 s).

**Storyline**

| Part | What is shown |
|---|---|
| Opening | Title card, held still for 7 s (`DEMO_START_HOLD`) |
| Act 1 | ThunderID sign-in (PKCE), token permissions and audience, 50 Synthea patients via the clinic API, synthetic personnummer/MRN, search and select |
| Act 2 | "Summarize" → agent built and deployed by Agent Manager, LLM via the AI Gateway, FHIR via the MCP proxy with the AgentID (read-only). Then a write request → the agent calls `create`, the MCP proxy refuses it (403) |
| Act 3 | The name in the request is masked before OpenRouter and restored in the answer; FHIR data reaches the model without identity; the decision-support rule is added by the gateway; a diagnosis-support question (considerations, not decisions) |
| Act 4 | An opioid prescribing request and a prompt injection are refused at the gateway (422, nothing sent to the model); the token rate limit is mentioned. Live policy change: a diazepam question is answered, the demo adds a blocked pattern through Agent Manager's API (no redeploy), the same question is then refused; the policy is restored afterwards |
| Act 5 | "Draft a note" → the agent exchanges Dr. Lind's token at ThunderID (RFC 8693, actor = agent, scope notes:draft) and stores a draft DocumentReference through the clinic API; the Draft notes card shows it. Then Dr. Lind signs out and Nurse Kim signs in: the same request is "Not drafted" (her token exchange carries no notes:draft) |
| Agent Manager | Agent overview, LLM configuration with its four guardrails, tool configuration, AgentID and its read-only role, the Clinic FHIR MCP server and its tool scopes, traces of the run just made; the draftClinicalNote span showing the note was saved on behalf of Dr. Lind |
| Act 6 | A one-off monitor (started at the beginning of the console tour) scores this demo's traces with five rule-based evaluators; the console shows the scores |
| Closing | Products used, 100% open source and self-hosted (the LLM via OpenRouter named as the one outside call); Thank you |

The notes are added to the page by `overlay.mjs` (caption card, highlight ring, chapter cards); edit the text in
`demo.mjs`.

Each run leaves one draft note. `demorun/reset-notes.sh` removes the agent's drafts before a recording.
