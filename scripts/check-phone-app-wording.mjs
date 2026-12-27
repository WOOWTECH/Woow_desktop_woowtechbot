#!/usr/bin/env node
// After branding/rebrand.sh, every sentence about upstream's phone app must name MausBot. The app fills a {app} left in
// such a sentence with this product's name ("Scan a code with the woowtechbot phone app"), so a key missing from
// UPSTREAM_APP_KEYS in branding/rebrand/rules.mjs fails here.
// usage: node scripts/check-phone-app-wording.mjs <rebranded source root>
import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { phoneAppSentenceMissed, UPSTREAM_APP_KEYS } from "../branding/rebrand/rules.mjs";

if (process.argv.length !== 3) {
  console.error("usage: node scripts/check-phone-app-wording.mjs <rebranded source root>");
  process.exit(2);
}
const root = resolve(process.argv[2]);
const PHONE_CARD = ["devicesPage.add.phoneLine", "devicesPage.addFlow.phoneLede"];
const problems = PHONE_CARD.filter((key) => !UPSTREAM_APP_KEYS.has(key)).map((key) => `${key}: not in UPSTREAM_APP_KEYS`);
for (const language of ["en", "zh-tw"]) {
  const catalog = JSON.parse(readFileSync(join(root, "src", "locales", `${language}.json`), "utf8"));
  if (language === "en") {
    for (const [key, value] of Object.entries(catalog)) if (phoneAppSentenceMissed(key, value)) problems.push(`en ${key}: ${value}`);
  }
  for (const key of PHONE_CARD) {
    const value = catalog[key];
    if (value === undefined) continue;
    if (!/MausBot/.test(value) || /\{app\}|woowtechbot/.test(value)) problems.push(`${language} ${key}: ${value}`);
  }
}
if (problems.length) {
  console.error(`phone app wording: ${problems.length} sentence(s) would name this product instead of the MausBot phone app:\n  ${problems.join("\n  ")}`);
  process.exit(1);
}
console.log("phone app wording: every sentence about upstream's phone app names MausBot");
