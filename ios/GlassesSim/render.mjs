// Screenshots the glasses screens (HTML from GlassesSim) at the display's 600x600 and composites
// them additively over a blurred room, the way an additive display reads through the lens.
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import { join, resolve } from "node:path";
// Reuse the glasses web app's Playwright and sharp (run `npm install` in glasses-app/ first).
const require = createRequire(new URL("../../glasses-app/package.json", import.meta.url));
const { chromium } = require("playwright");
const sharp = require("sharp");
const dir = resolve(process.argv[2]);
// Meta's real icons, from their web toolkit. A few come in one style only.
const icons = new URL("../../glasses-app/node_modules/@wearables-ui-toolkit/icons/dist/svg/", import.meta.url).pathname;
const icon = (name) => fs.readFileSync([name, name.replace("filled", "outline")].map((n) => join(icons, `${n}.svg`)).find(fs.existsSync), "utf8").replaceAll('"white"', '"currentColor"');
const screen = (frag) => `<!doctype html><html><head><meta charset="utf-8"><style>${CSS}</style></head><body>${frag.replace(/<i data-icon='(.*?)'><\/i>/g, (_, n) => icon(n))}</body></html>`;
const CSS = `
* { box-sizing: border-box; }
html, body { margin: 0; width: 600px; height: 600px; background: #000; color: #fff; overflow: hidden;
  font-family: "Optimistic Display", "SF Pro Display", system-ui, "Helvetica Neue", Arial, sans-serif; -webkit-font-smoothing: antialiased; }
/* Sizes and the way it grows upwards are measured in Meta's own preview. What sticks out at the top is cut off. */
body > .fb { width: 600px; height: 600px; justify-content: flex-end !important; }
.t { overflow-wrap: anywhere; }
.t.heading { font-size: 40px; line-height: 48px; font-weight: 700; }
.t.body { font-size: 28px; line-height: 36px; font-weight: 400; }
.t.meta { font-size: 22px; line-height: 28px; font-weight: 400; }
.t.secondary { color: rgba(255,255,255,0.62); }
.card { background: rgba(255,255,255,0.13); border-radius: 22px; }
.icon svg { display: block; width: 32px; height: 32px; } .icon { flex: none; }
.btn svg { display: block; width: 24px; height: 24px; }
.img.icon { width: 32px; height: 32px; flex: none; object-fit: contain; border-radius: 0; }
.img.fill { width: 100%; min-height: 0; max-height: 300px; object-fit: cover; }
.r-medium { border-radius: 18px; } .r-small { border-radius: 10px; }
.bg { display: flex; gap: 12px; height: 96px; flex: none; align-items: center; }
.btn { display: flex; align-items: center; gap: 8px; height: 72px; padding: 0 26px; border-radius: 36px; font-size: 20px; font-weight: 500; }
.btn.primary { background: #fff; color: #000; }
.btn.secondary { background: rgba(255,255,255,0.16); }
.btn.outline { border: 2px solid rgba(255,255,255,0.55); }
.btn.bare { width: 72px; padding: 0; justify-content: center; }
.btn.focus { outline: 3px solid rgba(255,255,255,0.9); outline-offset: 3px; }
`;
const room = `<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600"><defs>
  <linearGradient id="r" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3a4250"/><stop offset="0.6" stop-color="#4b4a4c"/><stop offset="1" stop-color="#2b2724"/></linearGradient>
  <radialGradient id="w"><stop offset="0" stop-color="#9fb4c8"/><stop offset="1" stop-color="#9fb4c8" stop-opacity="0"/></radialGradient>
  <radialGradient id="l"><stop offset="0" stop-color="#e6b47a"/><stop offset="1" stop-color="#e6b47a" stop-opacity="0"/></radialGradient></defs>
  <rect width="600" height="600" fill="url(#r)"/><ellipse cx="150" cy="200" rx="190" ry="150" fill="url(#w)" opacity="0.55"/>
  <ellipse cx="500" cy="330" rx="120" ry="120" fill="url(#l)" opacity="0.6"/><rect y="430" width="600" height="170" fill="#221f1c" opacity="0.6"/></svg>`;
const bg = await sharp(Buffer.from(room)).blur(24).linear(0.8, 0).png().toBuffer();
const scenes = fs.readFileSync(join(dir, "scenes.tsv"), "utf8").trim().split("\n").map((l) => l.split("\t"));
const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || undefined, args: ["--allow-file-access-from-files"] });
const page = await browser.newPage({ viewport: { width: 600, height: 600 } });
// The README's animation frames, several at a time.
const frames = join(dir, "frames");
const todo = fs.readdirSync(frames).filter((f) => f.endsWith(".frag.html"));
await Promise.all([...Array(Math.max(4, os.cpus().length))].map(async () => {
  const p = await browser.newPage({ viewport: { width: 600, height: 600 } });
  for (let f; (f = todo.pop()); ) {
    const file = join(frames, f.replace(".frag", ""));
    fs.writeFileSync(file, screen(fs.readFileSync(join(frames, f), "utf8")));
    await p.goto("file://" + file);
    await sharp(bg).composite([{ input: await p.screenshot({ timeout: 15000 }), blend: "screen" }]).png().toFile(file.replace(".html", ".png"));
  }
}));
for (const [name] of scenes) {
  const frag = fs.readFileSync(join(dir, `${name}.frag.html`), "utf8");
  const file = join(dir, `${name}.html`);
  fs.writeFileSync(file, screen(frag));
  await page.goto("file://" + file);
  await page.waitForLoadState("load");
  const png = join(dir, `${name}.png`);
  await page.screenshot({ path: png, timeout: 15000 });
  await sharp(bg).composite([{ input: png, blend: "screen" }]).png().toFile(join(dir, `${name}.glass.png`));
}
await browser.close();
// Contact sheet
const cols = 4, tile = 300, gap = 16, label = 40, rows = Math.ceil(scenes.length / cols);
const layers = [];
for (const [i, [name, caption]] of scenes.entries()) {
  const x = gap + (i % cols) * (tile + gap), y = gap + Math.floor(i / cols) * (tile + label + gap);
  layers.push({ input: await sharp(join(dir, `${name}.glass.png`)).resize(tile, tile).png().toBuffer(), left: x, top: y });
  layers.push({ input: Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${tile}" height="${label}"><text x="2" y="26" font-family="sans-serif" font-size="16" fill="#e8e8e8">${i + 1}. ${caption.replace(/&/g, "&amp;")}</text></svg>`), left: x, top: y + tile });
}
await sharp({ create: { width: cols * tile + (cols + 1) * gap, height: rows * (tile + label) + (rows + 1) * gap, channels: 4, background: "#141414" } })
  .composite(layers).png({ palette: true, quality: 90 }).toFile(join(dir, "sheet.png"));
console.log(`rendered ${scenes.length} scenes`);
