// On-screen notes for the recorded demo: a caption card, an optional highlight ring around an element, and
// full-screen chapter cards. Injected into whatever page is showing (they survive nothing: call again after navigation).

const STYLE = `
#demo-note{position:fixed;z-index:2147483646;max-width:440px;background:#0f172a;color:#f8fafc;border-radius:14px;
 padding:16px 18px 14px;box-shadow:0 18px 50px rgba(15,23,42,.35);font:15px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;
 opacity:0;transform:translateY(8px);transition:opacity .35s ease,transform .35s ease;pointer-events:none}
#demo-note.show{opacity:1;transform:none}
#demo-note .k{font-size:11px;letter-spacing:.08em;text-transform:uppercase;color:#fb923c;font-weight:700;margin-bottom:4px}
#demo-note .t{font-size:17px;font-weight:650;margin-bottom:6px}
#demo-note .b{color:#cbd5e1}
#demo-note .b b{color:#fff}
#demo-ring{position:fixed;z-index:2147483645;border:3px solid #fb923c;border-radius:12px;box-shadow:0 0 0 9999px rgba(15,23,42,.18);
 pointer-events:none;transition:all .35s ease;opacity:0}
#demo-ring.show{opacity:1}
#demo-chapter{position:fixed;inset:0;z-index:2147483647;display:flex;align-items:center;justify-content:center;
 background:radial-gradient(circle at 30% 20%,#1e293b,#0f172a 70%);color:#f8fafc;opacity:0;transition:opacity .5s ease;
 font:16px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
#demo-chapter.show{opacity:1}
#demo-chapter .w{max-width:760px;padding:0 40px}
#demo-chapter .k{font-size:13px;letter-spacing:.12em;text-transform:uppercase;color:#fb923c;font-weight:700}
#demo-chapter h1{font-size:44px;line-height:1.1;margin:10px 0 16px;font-weight:700}
#demo-chapter p{font-size:19px;color:#cbd5e1;margin:0}
#demo-note,#demo-chapter .w{zoom:${Number(process.env.DEMO_NOTE_ZOOM || 1)}}
`;

async function ensureStyle(page) {
  await page.evaluate((css) => {
    if (!document.getElementById("demo-style")) {
      const s = document.createElement("style"); s.id = "demo-style"; s.textContent = css; document.head.appendChild(s);
    }
  }, STYLE);
}

/** Show a caption. where: "br" | "bl" | "tr" | "tl" | "bc". target: optional locator to ring. */
export async function note(page, { kicker = "", title, body = "", where = "br", target = null }) {
  await ensureStyle(page);
  let box = null;
  if (target) {
    await target.scrollIntoViewIfNeeded().catch(() => {});
    box = await target.boundingBox().catch(() => null);
  }
  await page.evaluate(({ kicker, title, body, where, box }) => {
    let n = document.getElementById("demo-note");
    if (!n) { n = document.createElement("div"); n.id = "demo-note"; document.body.appendChild(n); }
    n.className = "";
    n.innerHTML = "";
    for (const [cls, html] of [["k", kicker], ["t", title], ["b", body]]) {
      if (!html) continue;
      const d = document.createElement("div"); d.className = cls; d.innerHTML = html; n.appendChild(d);
    }
    const pos = { br: { right: "24px", bottom: "24px" }, bl: { left: "24px", bottom: "24px" }, tr: { right: "24px", top: "84px" },
      tl: { left: "24px", top: "84px" }, bc: { left: "50%", bottom: "24px", transform: "translateX(-50%)" } }[where];
    Object.assign(n.style, { left: "", right: "", top: "", bottom: "" }, pos);
    let r = document.getElementById("demo-ring");
    if (!r) { r = document.createElement("div"); r.id = "demo-ring"; document.body.appendChild(r); }
    if (box) {
      Object.assign(r.style, { left: box.x - 8 + "px", top: box.y - 8 + "px", width: box.width + 16 + "px", height: box.height + 16 + "px" });
      r.className = "show";
    } else r.className = "";
    requestAnimationFrame(() => (n.className = "show"));
  }, { kicker, title, body, where, box });
}

export async function clearNote(page) {
  await page.evaluate(() => {
    document.getElementById("demo-note")?.classList.remove("show");
    document.getElementById("demo-ring")?.classList.remove("show");
  }).catch(() => {});
}

export async function chapter(page, { kicker, title, body }, ms) {
  await ensureStyle(page);
  await page.evaluate(({ kicker, title, body }) => {
    let c = document.getElementById("demo-chapter");
    if (!c) { c = document.createElement("div"); c.id = "demo-chapter"; document.body.appendChild(c); }
    c.innerHTML = `<div class="w"><div class="k"></div><h1></h1><p></p></div>`;
    c.querySelector(".k").textContent = kicker; c.querySelector("h1").textContent = title; c.querySelector("p").innerHTML = body;
    requestAnimationFrame(() => (c.className = "show"));
  }, { kicker, title, body });
  await page.waitForTimeout(ms);
  await page.evaluate(() => { const c = document.getElementById("demo-chapter"); if (c) c.className = ""; });
  await page.waitForTimeout(600);
  await page.evaluate(() => document.getElementById("demo-chapter")?.remove());
}
