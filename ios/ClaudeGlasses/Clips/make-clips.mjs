// Renders the full-screen glasses moments (intro, agent done) from the real brand SVGs,
// frame by frame, then encodes them with ffmpeg: a 600x600 MP4 here (for the README),
// and 12 stills a second in Resources/Clips, which the app steps through on the glasses. Black is see-through on the display.
//   node ios/ClaudeGlasses/Clips/make-clips.mjs [intro|done]      (needs ffmpeg and `npm install` in glasses-app/)
import { createRequire } from "node:module";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import { join } from "node:path";

const require = createRequire(new URL("../../../glasses-app/package.json", import.meta.url));
const { chromium } = require("playwright");
const brand = new URL("../../../glasses-app/src/assets/brand/", import.meta.url).pathname;
const outDir = new URL("./", import.meta.url).pathname;
const stills = new URL("../Resources/Clips/", import.meta.url).pathname;
const clawd = fs.readFileSync(join(brand, "clawd.svg"), "utf8");
const burst = fs.readFileSync(join(brand, "claude-starburst.svg"), "utf8");
const FPS = 30;

const PAGE = `<!doctype html><html><head><style>
  html,body{margin:0;width:600px;height:600px;background:#000;overflow:hidden;font-family:"Helvetica Neue",Arial,sans-serif}
  .abs{position:absolute;left:0;top:0;transform-origin:50% 50%}
  svg{width:100%;height:100%;display:block}
  #clawd svg{image-rendering:pixelated;shape-rendering:crispEdges}
  .word{color:#fff;font-weight:650;letter-spacing:-1px;white-space:nowrap}
</style></head><body>
  <div id="glow" class="abs" style="width:600px;height:600px;background:radial-gradient(circle at 50% 50%, rgba(217,119,87,.55), rgba(217,119,87,0) 45%)"></div>
  <div id="sparks"></div>
  <div id="burst" class="abs" style="width:150px;height:150px">${burst}</div>
  <div id="clawd" class="abs" style="width:150px;height:150px">${clawd}</div>
  <div id="word" class="abs word" style="font-size:72px"></div>
  <div id="sub" class="abs word" style="font-size:28px;font-weight:500;color:rgba(255,255,255,.65);letter-spacing:0"></div>
</body></html>`;

// Helpers available in the page.
const HELPERS = `
  window.clamp = (x) => Math.max(0, Math.min(1, x));
  window.ease = (x) => 1 - Math.pow(1 - clamp(x), 3);
  window.back = (x) => { x = clamp(x); const c = 1.9; return 1 + (c + 1) * Math.pow(x - 1, 3) + c * Math.pow(x - 1, 2); };
  window.place = (id, x, y, s = 1, r = 0, o = 1) => {
    const el = document.getElementById(id);
    el.style.transform = 'translate(' + (x - el.offsetWidth / 2) + 'px,' + (y - el.offsetHeight / 2) + 'px) rotate(' + r + 'deg) scale(' + s + ')';
    el.style.opacity = o;
  };
  window.sparks = (n, t, cx, cy) => {
    const box = document.getElementById('sparks');
    if (!box.children.length) for (let i = 0; i < n; i++) {
      const d = document.createElement('div'); d.className = 'abs'; d.style.width = d.style.height = '34px';
      d.innerHTML = document.getElementById('burst').innerHTML; box.appendChild(d);
    }
    [...box.children].forEach((d, i) => {
      const a = (i / n) * Math.PI * 2 + 0.3, dist = 60 + 190 * ease(t);
      const s = (1 - clamp(t)) * (i % 2 ? 0.8 : 1.1);
      d.style.transform = 'translate(' + (cx + Math.cos(a) * dist - 17) + 'px,' + (cy + Math.sin(a) * dist - 17) + 'px) rotate(' + (t * 280) + 'deg) scale(' + s + ')';
      d.style.opacity = t <= 0 ? 0 : 1 - clamp(t);
    });
  };
`;

// Each scene sets the page for time t (seconds).
const scenes = {
  intro: {
    seconds: 2.0,
    frame: `(t) => {
      document.getElementById('word').textContent = 'Claude';
      document.getElementById('sub').textContent = 'Ready when you are';
      const b = back(t / 0.6);
      place('glow', 300, 300, 0.6 + 0.6 * ease(t / 0.8), 0, 0.9 * ease(t / 0.5) * (1 - 0.5 * clamp((t - 1.2) / 0.8)));
      // Starburst spins in, then slides left to make room for the word.
      const slide = ease((t - 0.55) / 0.45);
      place('burst', 300 - 170 * slide, 270, 0.15 + 0.85 * b, (1 - clamp(t / 0.9)) * -220, clamp(t / 0.2));
      place('word', 340 + 50 * slide - 20 * slide, 270, 1, 0, ease((t - 0.7) / 0.35));
      place('sub', 300, 360, 1, 0, ease((t - 1.05) / 0.35));
      // Clawd hops up from the bottom edge.
      const h = clamp((t - 1.0) / 0.5), hop = Math.sin(h * Math.PI) * 48;
      place('clawd', 300, 470 + (1 - ease(h)) * 160 - hop, 0.75, 0, h > 0 ? 1 : 0);
    }`,
  },
  done: {
    seconds: 1.8,
    frame: `(t) => {
      document.getElementById('word').textContent = '';
      document.getElementById('sub').textContent = 'Finished';
      place('glow', 300, 260, 0.5 + 0.9 * ease(t / 0.5), 0, 0.9 * (1 - clamp((t - 0.6) / 1.2)));
      // Two happy hops, squashing a little as he lands.
      const hop = Math.abs(Math.sin(clamp(t / 1.1) * Math.PI * 2));
      const squash = t < 1.1 ? 0.08 * (1 - clamp(hop / 0.3)) : 0;
      place('clawd', 300, 270 - hop * 70, 1.1 * back(t / 0.35), 0, 1);
      document.getElementById('clawd').style.transform += ' scaleY(' + (1 - squash) + ') scaleX(' + (1 + squash) + ')';
      sparks(10, (t - 0.25) / 1.2, 300, 260);
      place('burst', 300, 120, 0.001, 0, 0);
      place('word', 300, 120, 1, 0, 0);
      place('sub', 300, 420, 1, 0, ease((t - 0.4) / 0.4));
    }`,
  },
};

const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || undefined });
const page = await browser.newPage({ viewport: { width: 600, height: 600 } });
fs.mkdirSync(stills, { recursive: true });
for (const [name, scene] of Object.entries(scenes).filter(([n]) => !process.argv[2] || n === process.argv[2])) {
  await page.setContent(PAGE);
  await page.evaluate(HELPERS);
  const tmp = fs.mkdtempSync(join(os.tmpdir(), `clip-${name}-`));
  const frames = Math.round(scene.seconds * FPS);
  for (let i = 0; i < frames; i++) {
    await page.evaluate(`(${scene.frame})(${i / FPS})`);
    await page.screenshot({ path: join(tmp, `${String(i).padStart(3, "0")}.png`) });
  }
  execFileSync("ffmpeg", ["-y", "-loglevel", "error", "-framerate", String(FPS), "-i", join(tmp, "%03d.png"),
    "-c:v", "libx264", "-profile:v", "main", "-pix_fmt", "yuv420p", "-crf", "20", "-movflags", "+faststart", join(outDir, `${name}.mp4`)]);
  execFileSync("ffmpeg", ["-y", "-loglevel", "error", "-i", join(outDir, `${name}.mp4`), "-vf", "fps=12.5,scale=480:-1",
    "-start_number", "0", "-q:v", "4", join(stills, `${name}-%d.jpg`)]);
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(`${name}.mp4  ${frames} frames`);
}
await browser.close();
