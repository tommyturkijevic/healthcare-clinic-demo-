// Headless check of Act 1 sign-in: SPA (localhost:5175) -> ThunderID PKCE -> signed-in shell.
// Usage: node tools/ui-check/signin.mjs   (reads DR_LIND_* / NURSE_KIM_* from ../../.env; prints no secrets)
import { chromium } from "playwright";
import { readFileSync, mkdirSync } from "node:fs";

const env = Object.fromEntries(readFileSync(new URL("../../.env", import.meta.url), "utf8").split("\n")
  .filter((l) => l.includes("=") && !l.startsWith("#")).map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)]));
const SPA = process.env.SPA_URL || "http://localhost:5175";
mkdirSync(new URL("./out/", import.meta.url), { recursive: true });

async function check(label, user, pass) {
  const browser = await chromium.launch({ channel: process.env.PW_CHANNEL || "chrome" });  // installed Google Chrome, headless; no browser download
  const page = await browser.newPage();
  const errors = [];
  page.on("console", (m) => m.type() === "error" && !m.location().url.endsWith("/favicon.ico") && errors.push(m.text()));  // ThunderID gate asks for /favicon.ico at the IdP root (401): harmless
  await page.goto(SPA);
  const signedOutShellVisible = await page.getByTestId("signed-in-user").isVisible().catch(() => false);
  await page.getByRole("button", { name: /sign in/i }).click();
  await page.waitForURL(/idp\.clinic\.localhost:8080/, { timeout: 15000 });
  await page.locator("input#username, input[name=username]").first().fill(user);
  await page.locator("input[type=password]").fill(pass);
  await page.getByRole("button", { name: /sign in/i }).click();
  await page.waitForURL(SPA + "/**", { timeout: 20000 });
  await page.getByTestId("signed-in-user").waitFor({ timeout: 20000 });
  await page.waitForFunction(() => document.querySelector('[data-testid="scopes"]')?.textContent !== "—", null, { timeout: 5000 }).catch(() => {});
  await page.getByTestId("patient-table").or(page.getByTestId("patients-error")).waitFor({ timeout: 20000 });
  const patients = await page.getByTestId("patient-count").textContent().catch(() => null);
  const patientsError = await page.getByTestId("patients-error").textContent({ timeout: 500 }).catch(() => null);
  await page.getByLabel("Search patients").fill("Predovic");
  await page.waitForFunction(() => document.querySelector('[data-testid="patient-count"]')?.textContent === "1", null, { timeout: 5000 }).catch(() => {});
  const search = await page.getByTestId("patient-count").textContent().catch(() => null);
  await page.getByLabel("Search patients").fill("");
  await page.waitForFunction(() => Number(document.querySelector('[data-testid="patient-count"]')?.textContent) > 1, null, { timeout: 5000 }).catch(() => {});
  const name = await page.getByTestId("signed-in-user").textContent();
  const scopes = await page.getByTestId("scopes").textContent();
  await page.screenshot({ path: new URL(`./out/${label}.png`, import.meta.url).pathname, fullPage: true });
  await browser.close();
  console.log(JSON.stringify({ label, signedOutShellVisible, name, scopes, patients, searchPredovic: search, patientsError, consoleErrors: errors.map((e) => e.slice(0, 160)) }));
}

await check("dr-lind", env.DR_LIND_USERNAME, env.DR_LIND_PASSWORD);
await check("nurse-kim", env.NURSE_KIM_USERNAME, env.NURSE_KIM_PASSWORD);
