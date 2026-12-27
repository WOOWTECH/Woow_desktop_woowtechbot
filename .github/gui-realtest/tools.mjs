// Read the tool list a running woowtechbot really hands its model: point the app at a scripted loopback model (on this
// runner only, synthetic key), send one message from a new bot and keep the tool names of the model request. The bot is
// allowed both document_read (a control that must be listed) and generate_file (must be left out on a host without the
// document renderer, which the desktop app never has). A second bot with the default settings is checked the same way.
// Requests go through the app's own page over DevTools, the way the window talks to its bundled server.
//
// Usage: node tools.mjs OUTDIR [PORT]   -> OUTDIR/tools.json; exit 0 when both turns reached the model
import { createServer } from "node:http";
import { mkdirSync, writeFileSync } from "node:fs";

const [out, port = "9333"] = process.argv.slice(2);
mkdirSync(out, { recursive: true });
const result = { requests: [], bots: {}, errors: [] };
const save = () => writeFileSync(`${out}/tools.json`, JSON.stringify(result, null, 1));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const MODEL = "gui-probe-model";

let capture = null;
const frame = (delta, reason) => `data: ${JSON.stringify({ choices: [{ index: 0, delta, finish_reason: reason }] })}\n\n`;
const provider = createServer(async (req, res) => {
  try {
    if (req.method === "GET") { res.setHeader("content-type", "application/json"); res.end(JSON.stringify({ data: [{ id: MODEL }] })); return; }
    let raw = ""; for await (const c of req) { raw += c; if (raw.length > 8 * 1024 * 1024) throw new Error("request too large"); }
    const body = JSON.parse(raw);
    const names = (body.tools || []).map((t) => t.function?.name || t.name).filter(Boolean);
    const system = (body.messages || []).filter((m) => m.role === "system").map((m) => typeof m.content === "string" ? m.content : JSON.stringify(m.content)).join("\n");
    const entry = { bot: capture, toolCount: names.length, names, systemMentionsGenerateFile: (system.match(/generate_file/g) || []).length,
      systemSnippets: [...system.matchAll(/generate_file/g)].slice(0, 4).map((m) => system.slice(Math.max(0, m.index - 160), m.index + 80)) };
    result.requests.push(entry);
    res.writeHead(200, { "content-type": "text/event-stream" });
    res.end(frame({ content: "ok" }, "stop") + "data: [DONE]\n\n");
  } catch (e) { result.errors.push(`provider: ${e.message}`); if (!res.headersSent) res.writeHead(500); res.end(); }
});
await new Promise((r, j) => { provider.once("error", j); provider.listen(0, "127.0.0.1", r); });

const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
const target = list.find((t) => t.type === "page" && /^http:\/\/127\.0\.0\.1:\d+\/(\?[^#]*)?(#.*)?$/.test(t.url));
if (!target) { result.errors.push("no window page"); save(); process.exit(2); }
const ws = new WebSocket(target.webSocketDebuggerUrl);
let id = 0; const pending = new Map();
ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id && pending.has(d.id)) { pending.get(d.id)(d); pending.delete(d.id); } };
await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
// One API call from inside the page; returns { status, body }.
const api = (path, method = "GET", body) => new Promise((resolve) => {
  const n = ++id;
  const timer = setTimeout(() => { pending.delete(n); resolve({ status: 0, body: "timed out" }); }, 60000);
  const expression = `(async () => { const r = await fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)},
    headers: { "content-type": "application/json" }, ${body === undefined ? "" : `body: ${JSON.stringify(JSON.stringify(body))},`} });
    let b = null; try { b = await r.json(); } catch {} return { status: r.status, body: b }; })()`;
  pending.set(n, (d) => { clearTimeout(timer); resolve(d.result?.result?.value ?? { status: 0, body: d.result?.exceptionDetails?.exception?.description ?? null }); });
  ws.send(JSON.stringify({ id: n, method: "Runtime.evaluate", params: { expression, awaitPromise: true, returnByValue: true } }));
});
const expect = async (label, path, method, body, status) => {
  const r = await api(path, method, body);
  if (r.status !== status) throw new Error(`${label}: HTTP ${r.status} ${JSON.stringify(r.body).slice(0, 300)}`);
  return r.body;
};

async function turn(label, create, scope) {
  const { bot } = await expect(`${label} create`, "/api/bots", "POST", create, 201);
  let threadId = bot.threadId;
  if (scope) { const patched = await expect(`${label} scope`, `/api/bots/${bot.id}`, "PATCH", scope, 200); threadId = patched.bot.threadId; }
  capture = label;
  const before = result.requests.length;
  await expect(`${label} send`, `/api/bots/${bot.id}/messages`, "POST", { threadId, text: "Say ok." }, 202);
  const deadline = Date.now() + 90000;
  let terminal;
  while (Date.now() < deadline) {
    const r = await api(`/api/threads/${threadId}/messages?limit=50`);
    terminal = (r.body?.messages || []).find((m) => m.turnTerminal);
    if (terminal && result.requests.length > before) break;
    await sleep(1000);
  }
  const reqs = result.requests.slice(before).filter((q) => q.toolCount > 0);
  const names = [...new Set(reqs.flatMap((q) => q.names))].sort();
  result.bots[label] = { turnSucceeded: terminal?.turnSucceeded ?? null, requestsWithTools: reqs.length, toolCount: names.length, names,
    hasDocumentRead: names.some((n) => n.endsWith("document_read")), hasGenerateFile: names.some((n) => n.includes("generate_file")),
    systemMentionsGenerateFile: reqs.reduce((a, q) => a + q.systemMentionsGenerateFile, 0) };
  capture = null;
}

try {
  await expect("configure model", "/api/config", "PATCH", { openaiCompat: { key: "synthetic-runner-only",
    url: `http://127.0.0.1:${provider.address().port}/v1`, model: MODEL }, features: { agentsToolBridge: false, llmThreadTitles: false } }, 200);
  await expect("refresh models", "/api/instances/openaiCompat/refresh-models", "POST", {}, 200);
  const modelSelection = { instanceId: "openaiCompat", model: MODEL };
  await turn("allowed-both", { name: "GUI probe (scoped)", useDefaults: false, settings: { computer: "off", browser: false, mcpServers: [], toolScope: { allow: [] } },
    modelSelection, requireAvailableModel: true }, { computer: "off", browser: false, mcpServers: [], toolScope: { allow: ["mcp:agents:document_read", "mcp:agents:generate_file"] } });
  await turn("defaults", { name: "GUI probe (defaults)", useDefaults: true, settings: { computer: "off", browser: false }, modelSelection, requireAvailableModel: true });
} catch (e) { result.errors.push(String(e?.message || e)); }
save();
ws.close(); provider.closeAllConnections(); provider.close();
const ok = Object.keys(result.bots).length === 2 && Object.values(result.bots).every((b) => b.requestsWithTools > 0);
process.exit(ok ? 0 : 1);
