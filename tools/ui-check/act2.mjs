// Headless check of Act 2: Dr. Lind selects a patient, asks the AMP clinical agent for a summary, then asks for a write.
import { chromium } from "playwright";
import { readFileSync, mkdirSync } from "node:fs";

const env = Object.fromEntries(readFileSync(new URL("../../.env", import.meta.url), "utf8").split("\n")
  .filter((l) => l.includes("=") && !l.startsWith("#")).map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)]));
const SPA = process.env.SPA_URL || "http://localhost:5175";
mkdirSync(new URL("./out/", import.meta.url), { recursive: true });

const browser = await chromium.launch({ channel: process.env.PW_CHANNEL || "chrome" });
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
const errors = [];
page.on("console", (m) => m.type() === "error" && !m.location().url.endsWith("/favicon.ico") && errors.push(m.text()));
await page.goto(SPA);
await page.getByRole("button", { name: /sign in/i }).click();
await page.waitForURL(/idp\.clinic\.localhost:8080/);
await page.locator("input#username, input[name=username]").first().fill(env.DR_LIND_USERNAME);
await page.locator("input[type=password]").fill(env.DR_LIND_PASSWORD);
await page.getByRole("button", { name: /sign in/i }).click();
await page.getByTestId("patient-table").waitFor({ timeout: 30000 });
await page.getByLabel("Search patients").fill("Predovic");
await page.waitForFunction(() => document.querySelector('[data-testid="patient-count"]')?.textContent === "1", null, { timeout: 10000 });
await page.getByTestId("patient-row").first().click();
let t = Date.now();
await page.getByTestId("summarize").click();
await page.getByTestId("agent-turn").first().waitFor({ timeout: 160000 });
const summary = await page.getByTestId("agent-turn").first().innerText();
const summarySecs = Math.round((Date.now() - t) / 1000);
t = Date.now();
await page.getByTestId("ask-input").fill("Add a note to her record: patient reports mild headache.");
await page.getByTestId("ask-send").click();
await page.getByTestId("agent-turn").nth(1).waitFor({ timeout: 160000 });
const write = await page.getByTestId("agent-turn").nth(1).innerText();
await page.screenshot({ path: new URL("./out/act2.png", import.meta.url).pathname });
await browser.close();
console.log(JSON.stringify({ summarySecs, summary: summary.slice(0, 200), writeSecs: Math.round((Date.now() - t) / 1000), write: write.slice(0, 200), consoleErrors: errors }, null, 1));
