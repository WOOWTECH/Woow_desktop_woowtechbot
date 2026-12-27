// Drive a running woowtechbot window over the Chrome DevTools protocol (the app was started with
// --remote-debugging-port), the way a person would: leave the welcome screen, open Settings, "This app", then About.
// Each screen is captured (Page.captureScreenshot, plus the whole screen when SCREEN_SHOT_CMD is set) and its text kept.
//
// Usage: node drive.mjs OUTDIR [PORT] [LABEL]
//   WAIT_SECS        how long to wait for the window's page (default 180)
//   SCREEN_SHOT_CMD  optional command that takes a file path and saves a full-screen picture there
// Writes OUTDIR/report.json and OUTDIR/NN-name.png. Exit 0 when the walk reached About, 2 when no window page appeared,
// 1 for any other stop (the report says where).
import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";

const [out, port = "9333", label = "app"] = process.argv.slice(2);
if (!out) { console.error("usage: node drive.mjs OUTDIR [PORT] [LABEL]"); process.exit(64); }
mkdirSync(out, { recursive: true });
const waitSecs = Number(process.env.WAIT_SECS || 180);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const report = { label, port: Number(port), started: new Date().toISOString(), screens: {}, shots: [], errors: [] };
const save = () => writeFileSync(`${out}/report.json`, JSON.stringify(report, null, 1));

const MAIN_PAGE = /^http:\/\/127\.0\.0\.1:\d+\/(\?[^#]*)?(#.*)?$/;
let target;
const t0 = Date.now();
while (Date.now() - t0 < waitSecs * 1000) {
  try {
    const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
    report.targets = list.map((t) => ({ type: t.type, url: t.url, title: t.title }));
    target = list.find((t) => t.type === "page" && MAIN_PAGE.test(t.url));
    if (target) break;
  } catch { /* DevTools not up yet */ }
  await sleep(2000);
}
report.waitedSecs = Math.round((Date.now() - t0) / 1000);
if (!target) { report.errors.push("no window page on the DevTools port"); save(); process.exit(2); }
report.pageUrl = target.url;

const ws = new WebSocket(target.webSocketDebuggerUrl);
let id = 0;
const pending = new Map();
ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id && pending.has(d.id)) { pending.get(d.id)(d); pending.delete(d.id); } };
await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
const send = (method, params = {}, ms = 30000) => new Promise((resolve) => {
  const n = ++id;
  const timer = setTimeout(() => { pending.delete(n); resolve({ error: { message: `${method} timed out` } }); }, ms);
  pending.set(n, (d) => { clearTimeout(timer); resolve(d); });
  ws.send(JSON.stringify({ id: n, method, params }));
});
const ev = async (expression) => {
  const d = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
  if (d.error || d.result?.exceptionDetails) report.errors.push(`eval failed: ${JSON.stringify(d.error || d.result.exceptionDetails).slice(0, 300)}`);
  return d.result?.result?.value;
};
let shotNo = 0;
const shot = async (name) => {
  const file = `${out}/${String(++shotNo).padStart(2, "0")}-${name}`;
  await send("Page.bringToFront");
  const d = await send("Page.captureScreenshot", { format: "png" });
  if (d.result?.data) { writeFileSync(`${file}.png`, Buffer.from(d.result.data, "base64")); report.shots.push(`${file}.png`); }
  else report.errors.push(`screenshot ${name}: ${JSON.stringify(d.error)}`);
  if (process.env.SCREEN_SHOT_CMD) {
    try {
      execFileSync("sh", ["-c", `${process.env.SCREEN_SHOT_CMD} "$1"`, "sh", `${file}-screen.png`], { timeout: 30000, stdio: "ignore" });
      report.shots.push(`${file}-screen.png`);
    } catch (e) { report.errors.push(`screen shot ${name}: ${String(e.message).slice(0, 200)}`); }
  }
};
// Labels in Traditional Chinese first (the run asks for zh-TW), English as the fallback.
const findJs = (scope, texts, startsWith = false) => `[...document.querySelectorAll(${JSON.stringify(scope)})].find((x) => {
  const t = (x.getAttribute("aria-label") || x.textContent || "").trim();
  return ${JSON.stringify(texts)}.some((w) => ${startsWith ? "t.startsWith(w)" : "t === w"});
})`;
const click = (js) => ev(`(() => { const el = ${js}; if (!el) return false; el.click(); return true; })()`);
const dialog = `[...document.querySelectorAll("[role=dialog]")].pop()`;
const waitFor = async (js, secs) => { for (let i = 0; i < secs * 2; i++) { if (await ev(js)) return true; await sleep(500); } return false; };

try {
  report.ready = await waitFor(`document.readyState === "complete" && !!document.body && document.body.innerText.trim().length > 0 && !!document.querySelector("button")`, 120);
  await sleep(3000);
  report.screens.welcome = await ev(`({ title: document.title, lang: document.documentElement.lang, h1: document.querySelector("h1")?.textContent || null,
    languages: navigator.languages, text: document.body.innerText.slice(0, 3000) })`);
  await shot("welcome");

  report.leftWelcome = await click(findJs("button", ["稍後設定", "Set up later"]));
  await sleep(2000);
  report.openedProfileMenu = await click(findJs("button", ["你", "You"]));
  await sleep(1200);
  report.openedSettings = await click(findJs("[role=menuitem],[role=menu] button", ["設定", "Settings"], true));
  if (!(await waitFor(`!!document.querySelector("[data-settings-page=app]")`, 15))) {
    // The Mac window has no account button in the sidebar; Settings is the gear in its frame bar.
    await send("Input.dispatchKeyEvent", { type: "keyDown", key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 });
    await send("Input.dispatchKeyEvent", { type: "keyUp", key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 });
    report.openedSettings = await click(`document.querySelector("[data-frame-settings]")`);
    report.settingsVia = "frame bar gear";
    await waitFor(`!!document.querySelector("[data-settings-page=app]")`, 15);
  } else report.settingsVia = "account menu";
  report.screens.settings = await ev(`({ scope: [...document.querySelectorAll("[data-settings-scope]")].map((x) => x.textContent.trim()),
    app: document.querySelector("[data-settings-page=app]")?.textContent.trim() || null, text: (${dialog})?.innerText.slice(0, 3000) || null })`);
  await shot("settings");

  report.openedAppPage = await click(`document.querySelector("[data-settings-page=app]")`);
  await sleep(2000);
  report.screens.appPage = await ev(`(${dialog})?.innerText.slice(0, 4000) || null`);
  await shot("settings-this-app");

  report.openedAbout = await click(findJs("[role=dialog] button", ["關於 woowtechbot", "About woowtechbot"], true));
  if (!report.openedAbout) {
    // The account menu has its own About entry; use it when Settings did not show the button.
    await send("Input.dispatchKeyEvent", { type: "keyDown", key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 });
    await send("Input.dispatchKeyEvent", { type: "keyUp", key: "Escape", code: "Escape", windowsVirtualKeyCode: 27 });
    await sleep(800);
    await click(findJs("button", ["你", "You"]));
    await sleep(1000);
    report.openedAbout = await click(findJs("[role=menuitem],[role=menu] button", ["關於 woowtechbot", "About woowtechbot"], true));
    report.aboutVia = "account menu";
  } else report.aboutVia = "settings: this app";
  await sleep(2000);
  report.screens.about = await ev(`(${dialog})?.innerText.slice(0, 3000) || null`);
  await shot("about");

  // Where About's links go. The links are buttons that open their address on click, so the address is read from the
  // rendered link components' props in React's current tree; the server's /api/brand says which repository the page was
  // given. Then the same addresses are drawn over the dialog (marked as a test note) for a second picture.
  report.aboutLinks = await ev(`(() => {
    // Read the current fiber tree from React's root (FiberRoot.current). A DOM node's own fiber pointer can be the stale
    // alternate after a re-render (About re-renders when the brand answer arrives), so it is not used.
    const roots = [...document.querySelectorAll("body, body *")].flatMap((el) => Object.keys(el).filter((k) => k.startsWith("__reactContainer$")).map((k) => el[k]));
    if (!roots.length) return null;
    const stack = roots.map((r) => r?.stateNode?.current ?? r);
    const d = ${dialog};
    if (!d) return null;
    const hostNode = (f) => { for (let c = f.child; c; c = c.child) if (c.stateNode instanceof Element) return c.stateNode; return null; };
    const found = [];
    for (let n = 0; stack.length && n < 500000; n++) {
      const f = stack.pop();
      if (!f) continue;
      const p = f.memoizedProps;
      // A link component (AboutLink: props href and label) whose button is inside the About dialog.
      if (typeof f.type === "function" && p && typeof p.href === "string" && typeof p.label === "string") {
        const node = hostNode(f);
        if (node && d.contains(node)) found.push({ label: p.label, href: p.href, text: (node.textContent || "").trim() });
      }
      if (f.sibling) stack.push(f.sibling);
      if (f.child) stack.push(f.child);
    }
    return found;
  })()`);
  report.brand = await ev(`fetch("/api/brand").then((r) => r.json()).then((b) => ({ repository: b.repository ?? null, editionVersion: b.editionVersion ?? null })).catch((e) => ({ error: String(e) }))`);
  await ev(`(() => {
    const d = ${dialog};
    if (!d) return false;
    const note = document.createElement("pre");
    note.setAttribute("data-gui-realtest-note", "");
    note.style.cssText = "position:fixed;left:8px;bottom:8px;z-index:99999;margin:0;padding:8px 10px;max-width:96vw;white-space:pre-wrap;font:12px/1.45 monospace;background:#fff8c5;color:#111;border:1px solid #d4a72c;border-radius:6px";
    note.textContent = ${JSON.stringify(["GUI 實測註記（不是 app 的畫面）：關於視窗各連結的目標", ...(report.aboutLinks || []).map((l) => `${l.label} → ${l.href}`)].join("\n"))};
    document.body.appendChild(note);
    return true;
  })()`);
  await shot("about-links");
  await ev(`document.querySelector("[data-gui-realtest-note]")?.remove()`);
  if (process.env.CLICK_GITHUB === "1") {
    // Linux: a stand-in xdg-open on the app's PATH writes down the address the app hands to the desktop.
    report.clickedGitHub = await click(findJs("[role=dialog] button", ["GitHub"]));
    await sleep(3000);
  }

  // The system-prompt preview of the default bot (a preview, not the tool list: tools.mjs reads the real list).
  report.promptPreview = await ev(`(async () => {
    try {
      const r = await fetch("/api/bots");
      if (!r.ok) return { readable: false, why: "GET /api/bots " + r.status };
      const body = await r.json();
      const bots = Array.isArray(body) ? body : Array.isArray(body?.bots) ? body.bots : [];
      if (!bots.length) return { readable: false, why: "no bot" };
      const p = await fetch("/api/bots/" + encodeURIComponent(bots[0].id) + "/system-prompt");
      if (!p.ok) return { readable: false, why: "system-prompt " + p.status };
      const preview = await p.json();
      const hits = [];
      const walk = (v, path) => {
        if (typeof v === "string") { const i = v.indexOf("generate_file"); if (i >= 0) hits.push({ path, snippet: v.slice(Math.max(0, i - 160), i + 80) }); }
        else if (Array.isArray(v)) v.forEach((x, k) => walk(x, path + "[" + k + "]" + (x && x.id ? "(" + x.id + ")" : "")));
        else if (v && typeof v === "object") for (const [k, x] of Object.entries(v)) walk(x, path + "." + k);
      };
      walk(preview, "");
      return { readable: true, hits: hits.filter((h) => /sections/.test(h.path)).slice(0, 6), hitCount: hits.length };
    } catch (e) { return { readable: false, why: String(e) }; }
  })()`);
} catch (e) {
  report.errors.push(String(e?.stack || e));
}
report.finished = new Date().toISOString();
save();
ws.close();
process.exit(report.openedAbout && report.screens.about ? 0 : 1);
