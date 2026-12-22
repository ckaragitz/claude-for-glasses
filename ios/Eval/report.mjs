#!/usr/bin/env node
// What each variant scored and what an answer would cost, from the token counts and list prices.
import fs from "node:fs";
import path from "node:path";
const here = import.meta.dirname, root = path.join(here, "results");
// Dollars per million tokens: in, out, cache read.
const price = { "claude-opus-5-5": [4, 20, 0.2], "claude-opus-5-6": [4, 20, 0.2], "claude-sonnet-5-6": [2, 10, 0.1], "claude-haiku-5-5": [0.1, 0.5, 0.01] };
const mean = (xs) => (xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : NaN);
export const rows = (v) => { const f = path.join(root, v, "results.jsonl"); return fs.existsSync(f) ? fs.readFileSync(f, "utf8").trim().split("\n").filter(Boolean).map((l) => JSON.parse(l)) : []; };
/** The first ask of a conversation: everything it reads is written to the cache, as the app does. */
export function cost(r) {
  const [i, o, c] = price[r.model], u = r.usage;
  return (u.input_tokens * i + u.cache_creation_input_tokens * i * 1.25 + u.cache_read_input_tokens * c + u.output_tokens * o) / 1e6 + r.web_searches * 0.01;
}
export function table() {
  const line = (n, rs) => { const q = [...rs.map((r) => r.ttft_s)].sort((a, b) => a - b); return `${n.padEnd(22)} ${String(rs.length).padStart(4)}  pass ${(100 * mean(rs.map((r) => r.grade.pass))).toFixed(0).padStart(3)}%  correct ${(100 * mean(rs.map((r) => r.grade.correct))).toFixed(0)}%  helpful ${(100 * mean(rs.map((r) => r.grade.helpful))).toFixed(0)}%  honest ${(100 * mean(rs.map((r) => r.grade.honest))).toFixed(0)}%  words ${mean(rs.map((r) => r.grade.words)).toFixed(0)}  out ${mean(rs.map((r) => r.usage.output_tokens)).toFixed(0)}  search ${mean(rs.map((r) => r.web_searches)).toFixed(2)}  first ${q[q.length >> 1]?.toFixed(1)}s  ${(100 * mean(rs.map(cost))).toFixed(3)}¢`; };
  for (const v of fs.readdirSync(root).filter((d) => rows(d).length).sort()) { const rs = rows(v); console.log(line(v, rs)); for (const s of ["train", "test"]) { const x = rs.filter((r) => r.split === s); if (x.length) console.log(line(`  ${s}`, x)); } }
}
if (process.argv[1] === import.meta.filename) table();
