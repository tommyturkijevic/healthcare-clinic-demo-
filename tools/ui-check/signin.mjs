// Headless check of Act 1 sign-in: SPA (localhost:5175) -> ThunderID PKCE -> signed-in shell.
// Usage: node tools/ui-check/signin.mjs   (reads DR_LIND_* / NURSE_KIM_* from ../../.env; prints no secrets)
import { chromium } from "playwright";
import { readFileSync, mkdirSync } from "node:fs";

const env = Object.fromEntries(readFileSync(new URL("../../.env", import.meta.url), "utf8").split("\n")
  .filter((l) => l.includes("=") && !l.startsWith("#")).map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)]));
const SPA = process.env.SPA_URL || "http://localhost:5175";
mkdirSync(new URL("./out/", import.meta.url), { recursive: true });

async function check(label, user, pass) {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  const errors = [];
  page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
  await page.goto(SPA);
  const signedOutShellVisible = await page.getByTestId("signed-in-user").isVisible().catch(() => false);
  await page.getByRole("button", { name: /sign in/i }).click();
  await page.waitForURL(/idp\.clinic\.localhost:8080/, { timeout: 15000 });
  await page.getByLabel(/username/i).fill(user);
  await page.getByLabel(/password/i).fill(pass);
  await page.getByRole("button", { name: /sign in/i }).click();
  await page.waitForURL(SPA + "/**", { timeout: 20000 });
  await page.getByTestId("signed-in-user").waitFor({ timeout: 20000 });
  await page.waitForFunction(() => document.querySelector('[data-testid="scopes"]')?.textContent !== "—", null, { timeout: 5000 }).catch(() => {});
  const name = await page.getByTestId("signed-in-user").textContent();
  const scopes = await page.getByTestId("scopes").textContent();
  await page.screenshot({ path: new URL(`./out/${label}.png`, import.meta.url).pathname, fullPage: true });
  await browser.close();
  console.log(JSON.stringify({ label, signedOutShellVisible, name, scopes, consoleErrors: errors.length }));
}

await check("dr-lind", env.DR_LIND_USERNAME, env.DR_LIND_PASSWORD);
await check("nurse-kim", env.NURSE_KIM_USERNAME, env.NURSE_KIM_PASSWORD);
