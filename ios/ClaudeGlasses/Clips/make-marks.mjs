// Composites each mode's mark from the real brand SVGs, as a few still frames the glasses step through.
//   code: the starburst inside a little terminal window, with a blinking cursor
//   assistant: the starburst inside slowly turning rings
//   node ios/ClaudeGlasses/Clips/make-marks.mjs      (needs `npm install` in glasses-app/)
import { createRequire } from "node:module";
import fs from "node:fs";
import { join } from "node:path";

const require = createRequire(new URL("../../../glasses-app/package.json", import.meta.url));
const { chromium } = require("playwright");
const brand = new URL("../../../glasses-app/src/assets/brand/", import.meta.url).pathname;
const assets = new URL("../Resources/Assets.xcassets/", import.meta.url).pathname;
const burst = `data:image/svg+xml;base64,${fs.readFileSync(join(brand, "claude-starburst.svg")).toString("base64")}`;

const GREEN = "#A6C686", ICE = "#BFD4E8", SKY = "#6A9BCC";
const code = (cursor) => `
  <rect x="3" y="9" width="90" height="78" rx="13" fill="#10140d" stroke="${GREEN}" stroke-width="5"/>
  <path d="M3 28h90" stroke="${GREEN}" stroke-width="4"/>
  <circle cx="15" cy="19" r="3.4" fill="${GREEN}"/><circle cx="26" cy="19" r="3.4" fill="${GREEN}" opacity=".7"/><circle cx="37" cy="19" r="3.4" fill="${GREEN}" opacity=".45"/>
  <image href="${burst}" x="17" y="35" width="44" height="44"/>
  ${cursor ? `<rect x="69" y="61" width="13" height="16" fill="${GREEN}"/>` : ""}`;
const arc = (r, a, sweep, w, color, o = 1) => {
  const p = (d) => [48 + r * Math.cos((d * Math.PI) / 180), 48 + r * Math.sin((d * Math.PI) / 180)].map((n) => n.toFixed(2)).join(" ");
  return `<path d="M${p(a)}A${r} ${r} 0 ${sweep > 180 ? 1 : 0} 1 ${p(a + sweep)}" fill="none" stroke="${color}" stroke-width="${w}" stroke-linecap="round" opacity="${o}"/>`;
};
const assistant = (i) => {
  const t = i * 15;
  return [0, 120, 240].map((a) => arc(44, a + t, 78, 5, ICE)).join("") + [0, 180].map((a) => arc(34, a - t * 1.5, 110, 3, SKY, 0.9)).join("")
    + `<image href="${burst}" x="26" y="26" width="44" height="44"/>`;
};

// Places code can run, next to Clawd for the coding agent.
const line = `fill="none" stroke="${GREEN}" stroke-width="6" stroke-linejoin="round" stroke-linecap="round"`;
const computer = `<rect x="17" y="20" width="62" height="43" rx="7" ${line}/><path d="M7 76h82" ${line}/><path d="M34 34l9 8-9 8M50 51h12" ${line}/>`;
const cloud = `<path d="M27 75a18 18 0 0 1-2-35.9A25 25 0 0 1 73 44a15.6 15.6 0 0 1-3 31z" ${line}/><path d="M36 48l9 8-9 8M52 65h12" ${line}/>`;

const range = (n) => [...Array(n).keys()];
// The starburst breathes: it draws in and turns a little, then opens again.
const breathing = (i) => {
  const t = (i / 8) * 2 * Math.PI, k = 0.89 + 0.11 * Math.cos(t);
  return `<g transform="translate(48 48) rotate(${(14 * Math.sin(t)).toFixed(2)}) scale(${k.toFixed(3)}) translate(-48 -48)"><image href="${burst}" x="0" y="0" width="96" height="96"/></g>`;
};
// Clawd hops in whole pixels of the sprite (24 across), squashing as it lands.
const crab = `data:image/svg+xml;base64,${Buffer.from(fs.readFileSync(join(brand, "clawd.svg"), "utf8").replace('height="1em"', 'height="96"').replace('width="1em"', 'width="96"')).toString("base64")}`;
const hop = (i) => `<image href="${crab}" x="0" y="${[0, -6, -12, -6][i]}" width="96" height="96"/>`;
// The listening wave: rounded bars, taller in the middle. Whole turns only, so frame 8 is frame 0.
const wave = (i, live) => {
  const n = 31, gap = 524 / n, t = (i / 8) * 2 * Math.PI;
  return range(n).map((b) => {
    const x = b / (n - 1), hill = Math.sin(Math.PI * x) ** 1.4;
    const w = live ? 0.5 + 0.32 * Math.sin(b * 0.9 - t) + 0.18 * Math.sin(b * 1.7 + 2 * t) : 0.2 + 0.1 * Math.sin(b * 0.45 - t);
    const h = Math.max(7, 60 * hill * w);
    return `<rect x="${(b * gap + (gap - 7) / 2).toFixed(1)}" y="${((64 - h) / 2).toFixed(1)}" width="7" height="${h.toFixed(1)}" rx="3.5" fill="#E58A68" opacity="${(0.45 + 0.55 * hill).toFixed(2)}"/>`;
  }).join("");
};
const waves = Object.fromEntries(["calm", "live"].flatMap((k) => range(8).map((i) => [`wave-${k}-${i}`, wave(i, k === "live")])));

const marks = {
  "place-computer": computer, "place-cloud": cloud,
  "mark-code-0": code(true), "mark-code-1": code(false),
  ...Object.fromEntries(range(8).map((i) => [`mark-assistant-${i}`, assistant(i)])),
  ...Object.fromEntries(range(8).map((i) => [`burst-${i}`, breathing(i)])),
  ...Object.fromEntries(range(4).map((i) => [`hop-${i}`, hop(i)])),
};

const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || undefined });
const page = await browser.newPage({ viewport: { width: 800, height: 600 } });
for (const [name, art] of Object.entries({ ...marks, ...waves })) {
  const wide = name in waves, [w, h] = wide ? [524, 64] : [96, 96];
  const dir = join(assets, `${name}.imageset`);
  fs.mkdirSync(dir, { recursive: true });
  const images = [];
  for (const scale of [1, 2, 3]) {
    const width = wide ? w * scale / 2 : 64 * scale, height = wide ? h * scale / 2 : 64 * scale;
    const filename = `${name}@${scale}x.png`;
    await page.setContent(`<body style="margin:0;background:transparent"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" width="${width}" height="${height}" style="display:block">${art}</svg>`);
    await page.screenshot({ path: join(dir, filename), omitBackground: true, clip: { x: 0, y: 0, width, height } });
    images.push({ idiom: "universal", filename, scale: `${scale}x` });
  }
  fs.writeFileSync(join(dir, "Contents.json"), JSON.stringify({ images, info: { author: "xcode", version: 1 } }, null, 2) + "\n");
}
await browser.close();
console.log(`${Object.keys(marks).length} marks, ${Object.keys(waves).length} wave frames`);
