#!/usr/bin/env node
// woowtechbot desktop: the product name in the readable text of the Electron main process (electron/), the part the
// server editions never ship and branding/rebrand never touches. It reuses the server editions' scanner and keep rules
// (branding/rebrand/literals.mjs, rules.mjs) and adds the desktop's own technical names below.
//
// This is NOT run during a build. Its output is reviewed and recorded in patches/0041-desktop-electron-names.patch, so
// the build applies exactly the reviewed text. Re-run it on the source prepared up to 0040 when upstream changes, then
// review the diff and re-export the patch.
//
// Usage: node branding/rebrand-electron.mjs <prepared source root> [--dry-run]
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { findHits, loadTypescript, rewrite } from "./rebrand/literals.mjs";
import { catalogCopies } from "./rebrand/rules.mjs";

/** [file, text on the line]: names that stay, because something other than a person reads them. */
const DESKTOP_KEEP = [
  // macOS helper bundles: the bundle names are fixed by their Info.plist files, the build scripts and electron-builder.yml.
  ["electron/build-pointer-helper.mjs", "OpenMausBot Pointer.app"],
  ["electron/build-speech-helper.mjs", "OpenMausBot Speech.app"],
  ["electron/point-main.mjs", "OpenMausBot Pointer.app"],
  ["electron/speech.mjs", "OpenMausBot Speech.app"],
  // A marker written into synced files so the app recognises its own copies.
  ["electron/cloud-sync-mark.mjs", "OpenMausBot;"],
  // The folder My Cloud sync writes into (the cloud is not offered in this app; the folder name stays upstream's).
  ["electron/cloud-sync.mjs", "\"MausBot\""],
];

const root = process.argv[2] ? resolve(process.argv[2]) : "";
const dryRun = process.argv.includes("--dry-run");
if (!root) { console.error("usage: rebrand-electron.mjs <source root> [--dry-run]"); process.exit(2); }
const ts = loadTypescript(root);
const copies = catalogCopies(JSON.parse(readFileSync(join(root, "src/locales/en.json"), "utf8")));

const files = [];
const walk = (dir) => {
  for (const entry of readdirSync(join(root, dir), { withFileTypes: true })) {
    const path = `${dir}/${entry.name}`;
    if (entry.isDirectory()) { if (!["vendor", "resources", "node_modules"].includes(entry.name)) walk(path); }
    else if (/\.(?:mjs|cjs|js|html)$/.test(entry.name) && !/\.(?:node-)?test\.|fixture/.test(entry.name)) files.push(path);
  }
};
walk("electron");

let rewritten = 0, kept = 0;
for (const file of files.sort()) {
  const text = readFileSync(join(root, file), "utf8");
  const { hits } = findHits(ts, text, file, copies);
  for (const hit of hits) {
    if (!hit.keep && DESKTOP_KEEP.some(([f, line]) => f === file && hit.lineText.includes(line))) hit.keep = { cls: "desktop-technical" };
    if (hit.keep) kept += 1; else rewritten += 1;
    if (dryRun) console.log(`${hit.keep ? `keep ${hit.keep.cls}` : "rewrite"}\t${file}:${hit.line}\t${hit.lineText.trim().slice(0, 160)}`);
  }
  if (!dryRun && hits.some((hit) => !hit.keep)) writeFileSync(join(root, file), rewrite(text, hits));
}
console.error(`rebrand-electron: ${rewritten} names rewritten, ${kept} kept${dryRun ? " (dry run)" : ""}`);
void dirname(fileURLToPath(import.meta.url));
