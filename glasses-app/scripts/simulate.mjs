#!/usr/bin/env node
/**
 * Glasses simulation: drives the built web app against the relay in demo
 * (mock) mode, exactly as the wearer would with the D-pad and pinch, and
 * captures every state at the Ray-Ban Display's 600x600 resolution.
 *
 * For each scene it writes:
 *   <scene>.png           what the app renders (black = transparent on glass)
 *   <scene>.glass.png     an additive-display composite over a real-world-ish
 *                         backdrop: how it reads through the lens
 * and a contact sheet, sheet.png, of the whole flow.
 *
 * Usage: npm run build && node scripts/simulate.mjs [outDir]
 * Env:   CHROMIUM_PATH to use a specific Chromium binary.
 */
import {spawn} from 'node:child_process';
import {mkdirSync} from 'node:fs';
import {dirname, join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {chromium} from 'playwright';
import sharp from 'sharp';

const here = dirname(fileURLToPath(import.meta.url));
const appDir = resolve(here, '..');
const relayDir = resolve(appDir, '../relay');
const outDir = resolve(process.argv[2] ?? join(appDir, 'simulation'));
const port = 8900 + Math.floor(Math.random() * 90);
const base = `http://127.0.0.1:${port}`;
mkdirSync(outDir, {recursive: true});

const relay = spawn(join(relayDir, 'node_modules/.bin/tsx'), ['src/server.ts'], {
  cwd: relayDir,
  env: {
    ...process.env,
    PORT: String(port),
    CLAUDE_GLASSES_MOCK: '1',
    STATIC_DIR: join(appDir, 'dist'),
    MOCK_SPEED: process.env.MOCK_SPEED ?? '1',
  },
  stdio: ['ignore', 'ignore', 'inherit'],
});
const stop = () => relay.kill('SIGTERM');
process.on('exit', stop);

async function waitForRelay() {
  for (let i = 0; i < 100; i++) {
    try {
      if ((await fetch(`${base}/api/health`)).ok) return;
    } catch {}
    await new Promise(r => setTimeout(r, 150));
  }
  throw new Error('relay did not start');
}

/** A soft outdoor-ish backdrop: sky, horizon, warm ground, a little texture. */
async function backdrop() {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600">
    <defs>
      <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="#5d7389"/><stop offset="0.55" stop-color="#8a96a0"/>
        <stop offset="0.56" stop-color="#5b5a52"/><stop offset="1" stop-color="#3b3a35"/>
      </linearGradient>
    </defs>
    <rect width="600" height="600" fill="url(#sky)"/>
    <rect x="40" y="190" width="120" height="150" fill="#4e5660"/>
    <rect x="180" y="150" width="90" height="190" fill="#566069"/>
    <rect x="420" y="170" width="140" height="170" fill="#4a535c"/>
    <circle cx="330" cy="300" r="60" fill="#56684f"/>
  </svg>`;
  return sharp(Buffer.from(svg)).png().toBuffer();
}

const scenes = [];
let bg;
async function shot(page, name, caption) {
  const file = join(outDir, `${name}.png`);
  await page.screenshot({path: file});
  await sharp(bg).composite([{input: file, blend: 'screen'}]).png().toFile(join(outDir, `${name}.glass.png`));
  scenes.push({name, caption});
  console.log(`  ✓ ${name}: ${caption}`);
}

const waitText = (page, text, timeout = 20000) =>
  page.getByText(text, {exact: false}).first().waitFor({state: 'visible', timeout});

async function contactSheet() {
  const cols = 4;
  const tile = 300;
  const gap = 16;
  const label = 40;
  const rows = Math.ceil(scenes.length / cols);
  const width = cols * tile + (cols + 1) * gap;
  const height = rows * (tile + label) + (rows + 1) * gap;
  const layers = [];
  for (const [i, s] of scenes.entries()) {
    const x = gap + (i % cols) * (tile + gap);
    const y = gap + Math.floor(i / cols) * (tile + label + gap);
    const img = await sharp(join(outDir, `${s.name}.glass.png`)).resize(tile, tile).png().toBuffer();
    layers.push({input: img, left: x, top: y});
    const text = `<svg xmlns="http://www.w3.org/2000/svg" width="${tile}" height="${label}">
      <text x="2" y="26" font-family="sans-serif" font-size="17" fill="#e8e8e8">${i + 1}. ${s.caption.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</text></svg>`;
    layers.push({input: Buffer.from(text), left: x, top: y + tile});
  }
  await sharp({create: {width, height, channels: 4, background: '#141414'}})
    .composite(layers)
    .png()
    .toFile(join(outDir, 'sheet.png'));
}

async function main() {
  await waitForRelay();
  bg = await backdrop();
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH || undefined,
    args: ['--no-sandbox'],
  });
  const page = await browser.newPage({viewport: {width: 600, height: 600}, deviceScaleFactor: 1});
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => m.type() === 'error' && errors.push(m.text()));

  console.log('Ask Claude');
  await page.goto(base);
  await page.getByRole('textbox').first().waitFor({timeout: 20000});
  await page.waitForTimeout(600);
  await shot(page, '01-home', 'Home: ask anything');

  const input = page.getByRole('textbox').first();
  await input.fill("What's the weather in Chicago today?");
  await input.press('Enter');
  await waitText(page, 'Thinking');
  await page.waitForTimeout(900);
  await shot(page, '02-thinking', 'Claude thinking');
  await waitText(page, 'Searching the web');
  await page.waitForTimeout(500);
  await shot(page, '03-searching', 'Searching the web');
  await waitText(page, 'Answering');
  await page.waitForTimeout(1200);
  await shot(page, '04-answering', 'Streaming the answer');
  await waitText(page, 'Done', 30000);
  await page.waitForTimeout(300);
  await shot(page, '05-answer', 'Answer with sources');

  console.log('Agents');
  await page.goto(`${base}/agents`);
  await waitText(page, 'No agents yet');
  await shot(page, '06-agents-empty', 'Agents: none yet');
  await page.goto(`${base}/agents/new`);
  await page.getByRole('textbox').first().waitFor({timeout: 20000});
  await page.waitForTimeout(300);
  await shot(page, '07-new-task', 'New agent task');

  const task = page.getByRole('textbox').first();
  await task.fill('Fix the failing test in my app');
  await task.press('Enter');
  await page.waitForURL(/\/runs\//);
  await waitText(page, 'Reading a file');
  await page.waitForTimeout(700);
  await shot(page, '08-agent-working', 'Agent working');
  await page.waitForURL(/\/approve$/, {timeout: 30000});
  await waitText(page, 'THE AGENT WANTS TO');
  await page.waitForTimeout(300);
  await shot(page, '09-approval', 'Agent asks permission');
  await page.getByRole('button', {name: 'Allow'}).click();
  await page.waitForURL(/\/runs\/[^/]+$/);
  await page.waitForTimeout(900);
  await shot(page, '10-approved', 'Approved, continuing');
  await page.getByRole('textbox').first().waitFor({timeout: 40000});
  await page.waitForTimeout(300);
  await shot(page, '11-agent-done', 'Agent reports back');

  // A research agent left running, then the list.
  const r = await fetch(`${base}/api/runs`, {
    method: 'POST',
    headers: {'content-type': 'application/json'},
    body: JSON.stringify({task: 'Research the best robot vacuum under $400'}),
  });
  if (!r.ok) throw new Error(`start run: ${r.status}`);
  await page.goto(`${base}/agents`);
  await page.waitForTimeout(2500);
  await shot(page, '12-agents-list', 'Agents list');

  await browser.close();
  await contactSheet();
  if (errors.length) {
    console.error('Browser errors:\n' + errors.join('\n'));
    process.exitCode = 1;
  }
  console.log(`\nWrote ${scenes.length} scenes and sheet.png to ${outDir}`);
}

main()
  .catch(err => {
    console.error(err);
    process.exitCode = 1;
  })
  .finally(() => {
    stop();
    process.exit();
  });
