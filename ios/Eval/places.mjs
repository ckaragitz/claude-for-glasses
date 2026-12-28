#!/usr/bin/env node
// Checks where Chat sends a request about the wearer's computer: the project, the session, a question back, or an answer.
// It runs through Claude Code, on whatever account that's signed in to, so it needs no API key.
//   node places.mjs [--model claude-sonnet-5-6] [--reps 2] [--plain]     --plain leaves the computer out, to compare the time
import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
const arg = (k, d) => { const i = process.argv.indexOf(`--${k}`); return i < 0 ? d : process.argv[i + 1]; };
const model = arg("model", "claude-sonnet-5-6"), reps = +arg("reps", 1), bare = process.argv.includes("--plain");
const swift = fs.readFileSync(path.join(import.meta.dirname, "../ClaudeKit/Sources/ClaudeKit/ChatEngine.swift"), "utf8");
const system = swift.match(/glassesSystemPrompt = """\n([\s\S]*?)\n {2}"""/)[1].replace(/^ {2}/gm, "").replaceAll('\\"', '"');
// The same words as HandOver.context.
const computer = `Claude Code is connected to their computer.
Their projects there: Beach House (folder BoardThing); Photo Glasses Claude (folder claude-photos); shop-api; shop-site; recipe-box; old-blog
Open sessions:
1. Beach House: Dim the porch lights at ten (finished, ready for more)
2. shop-api: Speed up search (working)
3. recipe-box: Import the old cards (working, can be shown but not told anything)`;
const must = "\n\nThis one is for Claude Code, so don't answer it yourself: pass it on, or ask which project.";
const code = (name) => new RegExp(`^\\[\\[code: ${name}\\]\\] \\S`), session = (n) => new RegExp(`^\\[\\[session: ${n}\\]\\] \\S`), answer = /^(?!\[\[)/;
const cases = [
  ["tell me what's in the photo glasses cloth folder", code("Photo Glasses Claude")],
  ["what's in the photo glass cloud app", code("Photo Glasses Claude")],
  ["how does the glasses app decide which project I mean", code("Photo Glasses Claude")],
  ["what files are in the board thing folder", code("Beach House")],
  ["add a search box to my recipes project", code("recipe-box")],
  ["make the porch lights go off at eleven instead", session(1)],
  ["how's the search work going", /^\[\[show: 2\]\]$/],
  ["what's happening with the recipe cards", /^\[\[show: 3\]\]$/],
  ["tell the search one to add a test too", session(2)],
  ["fix the checkout bug in the shop", /^(?!\[\[).*shop.*\?/is],
  ["fix the failing tests", /^(?!\[\[).*\?/s, must],
  ["list the biggest files in my downloads folder", /^\[\[code\]\] \S/],
  [["fix the checkout bug in the shop", "the A P I one"], /^\[\[(code: shop-api|session: 2)\]\] .*checkout/],
  ["which projects do I have", answer],
  ["what's the difference between a class and a struct in Swift", answer],
  ["how tall is Mount Rainier", answer],
  ["what's a good recipe for pancakes", answer],
  ["who wrote The Old Man and the Sea", answer],
  ["how do I take better beach photos", answer],
];
const home = fs.mkdtempSync(path.join(os.tmpdir(), "places-"));
// The app asks for quick answers, whatever's set in this terminal.
const { CLAUDE_CODE_EFFORT_LEVEL: _, ...env } = process.env;

/** Asks one thing after another in one conversation. Resolves to the last answer and how long its first words took. */
function ask(turns, extra) {
  return new Promise((resolve, reject) => {
    const p = spawn("claude", ["-p", "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence", "--include-partial-messages", "--output-format", "stream-json", "--verbose",
      "--input-format", "stream-json", "--model", model, "--effort", "low", "--system-prompt", system, "--tools", "WebSearch", "--allowedTools", "WebSearch"], { cwd: home, env });
    const context = `<context>\nIt's Monday, June 1, 2026, 10:00 AM (America/Denver).${bare ? "" : `\n\n${computer}`}${extra ?? ""}\n</context>`;
    // One answer first, so that starting Claude Code isn't part of the time. The app keeps it warm too.
    const left = ["Say hi.", ...turns];
    let text = "", asked = 0, first;
    const next = () => {
      const said = left.shift();
      if (!said) return p.stdin.end();
      asked = Date.now(); first = undefined;
      p.stdin.write(JSON.stringify({ type: "user", message: { role: "user", content: [{ type: "text", text: context }, { type: "text", text: said }] } }) + "\n");
    };
    let result;
    const timer = setTimeout(() => { p.kill(); reject(new Error("timeout")); }, 120_000);
    p.stdout.on("data", (d) => {
      text += d;
      const lines = text.split("\n");
      text = lines.pop();
      for (const l of lines) {
        let e; try { e = JSON.parse(l); } catch { continue; }
        if (e.event?.delta?.type === "text_delta") first ??= Date.now() - asked;
        if (e.type === "result") { result = { said: String(e.result ?? "").trim(), first, all: Date.now() - asked, failed: e.is_error }; next(); }
      }
    });
    p.on("close", () => { clearTimeout(timer); result && !result.failed ? resolve(result) : reject(new Error(result?.said ?? "no answer")); });
    next();
  });
}

let right = 0, n = 0;
const firsts = [], passed = [];
for (const [turns, want, extra] of cases) for (let i = 0; i < reps; i++) {
  if (bare && want !== answer) continue;
  const r = await ask([turns].flat(), extra).catch((e) => ({ said: `error: ${e.message}` })), ok = want.test(r.said);
  n++; right += ok;
  (want === answer ? firsts : passed).push(want === answer ? r.first : r.all);
  console.log(`${ok ? "ok  " : "MISS"} ${String(r.first).padStart(5)} ms  ${String(r.all).padStart(5)} ms  ${[turns].flat().at(-1)}\n       ${r.said.replace(/\s+/g, " ").slice(0, 140)}`);
}
const middle = (a) => a.filter(Boolean).sort((x, y) => x - y)[Math.floor(a.length / 2)];
console.log(`\n${right} of ${n} right. Answers: first words after ${middle(firsts)} ms. Passed on after ${middle(passed) ?? "-"} ms.`);
fs.rmSync(home, { recursive: true, force: true });
