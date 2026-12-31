// What the Claude app and Claude Code on this computer may know about the wearer.
//
// Their memory lives on the iPhone. When they turn on "Use on my computer" there, the phone sends a copy here, and
// `recall` reads it. What Claude wants to add goes the other way: it waits here until they keep it on the phone, so
// nothing a web page or a file says can slip into their memory. Only what the daily task sends, which reads nothing but
// the two memories, can be saved there right away, if they've turned that on.
import { randomBytes, randomUUID } from "node:crypto";
import { readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { HttpError } from "./sessions.ts";

export const KINDS = ["person", "project", "decision", "todo", "fact"] as const;
export type Kind = (typeof KINDS)[number];
/**
 * Something Claude wants to add. With `adds` it goes with what the phone knows by that kind and name, and otherwise it
 * replaces that. Several facts about the same thing are on a line each.
 */
export interface Offered { id: string; kind: Kind; name: string; note: string; at: number; adds?: true; sync?: true; asked?: true }
interface Kept { about?: string; facts?: string[]; saves?: boolean; adds?: boolean; code?: string; waiting: Offered[] }

/** About 5,000 tokens for a question, and twice that for everything, which the daily task compares with its own. */
const ROOM = 20_000;
/** The part of a long entry that's closest to what's asked. Nothing when even that doesn't fit. */
function shorten(entry: string, most: number, hits: (s: string) => number): string | undefined {
  const parts = entry.split(/(?<=[.!?]) /), more = " (There's more about this.)";
  let room = most - more.length - parts[0]!.length;
  if (room < 0) return undefined;
  const keep = new Set([0]);
  for (const i of [...parts.keys()].slice(1).sort((a, b) => hits(parts[b]!) - hits(parts[a]!))) {
    if (parts[i]!.length + 1 > room) continue;
    keep.add(i);
    room -= parts[i]!.length + 1;
  }
  return parts.filter((_, i) => keep.has(i)).join(" ") + more;
}
const MOST_WAITING = 1000;

const line = (v: unknown, most: number) => (typeof v === "string" ? [...v.replace(/\s+/g, " ").trim()].slice(0, most).join("") : "");
const key = (s: string) => s.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "") || s;
const lines = (note: string) => note.split("\n").filter(Boolean);
const words = (s: string) => new Set(s.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter((w) => w.length > 2));

export class Memory {
  private kept: Kept = { waiting: [] };
  private watchers = new Set<(e: { type: "memory"; waiting: number }) => void>();

  /** Without a file it lasts as long as the server does. */
  constructor(private file?: string) {
    if (!file) return;
    try {
      const k = JSON.parse(readFileSync(file, "utf8")) as Partial<Kept>;
      this.kept = { ...(Array.isArray(k.facts) ? { facts: k.facts.map(String), about: String(k.about ?? ""), saves: k.saves === true, adds: k.adds === true, ...(k.saves === true && typeof k.code === "string" ? { code: k.code } : {}) } : {}), waiting: Array.isArray(k.waiting) ? k.waiting : [] };
    } catch { /* nothing yet, or damaged: the phone sends its copy again */ }
  }

  get shared() { return this.kept.facts !== undefined; }
  get waiting(): Offered[] { return this.kept.waiting; }
  /**
   * The phone saves what the daily task sends without asking. An older app can't add to what it has: it would replace
   * all it knows by a name with the one thing that's new, so there everything waits for a yes.
   */
  get saves() { return this.kept.saves === true && this.kept.adds === true; }

  // For the phone -------------------------------------------------------------

  /** Replaces the copy with what the phone knows now. */
  share(about: unknown, facts: unknown, saves: unknown = false, adds: unknown = false) {
    if (!Array.isArray(facts)) throw new HttpError(400, "Missing facts");
    // Turning it off ends what the task may do. The next one gets a new code.
    const { code, ...kept } = this.kept;
    this.save({ ...kept, ...(saves === true && code ? { code } : {}), about: typeof about === "string" ? about.trim().slice(0, 8000) : "", facts: facts.map((f) => line(f, 100_000)).filter(Boolean), saves: saves === true, adds: adds === true });
  }

  /** Forgets the copy. What's still waiting for the phone stays. */
  unshare() { this.save({ waiting: this.kept.waiting }); }

  /** The phone kept or dropped these. Without ids, all of them. */
  settle(ids?: string[]) {
    this.save({ ...this.kept, waiting: ids ? this.kept.waiting.filter((w) => !ids.includes(w.id)) : [] });
  }

  /** Hears when there's something new for the phone. */
  watch(on: (e: { type: "memory"; waiting: number }) => void): () => void {
    this.watchers.add(on);
    return () => { this.watchers.delete(on); };
  }

  /**
   * The code in the daily task's instructions. Facts that come with it can be saved without a yes, because that task
   * reads nothing but the two memories. The chat that made the task has seen it too, and is told not to use it.
   */
  taskCode(): string {
    if (!this.kept.code) this.save({ ...this.kept, code: randomBytes(12).toString("hex") });
    return this.kept.code!;
  }

  isTask(code: unknown): boolean { return this.kept.code !== undefined && code === this.kept.code; }

  // For Claude on this computer -----------------------------------------------

  /** What's known, what bears on `about` first. Everything, as long as it's not too much. Nothing when it isn't shared. */
  recall(about = ""): string | undefined {
    if (!this.kept.facts) return undefined;
    // The phone may not get what the task sent for days, and the task shouldn't send it again until then.
    const facts = [...this.kept.facts, ...this.kept.waiting.filter((w) => w.sync).map((w) => `[${w.kind}, on its way to their iPhone] ${w.name}: ${w.note.replace(/([.!?])?\n/g, (_, end?: string) => `${end ?? "."} `)}`)];
    const want = words(about);
    const hits = (f: string) => [...words(f)].filter((w) => want.has(w)).length;
    // Sorting keeps the phone's order, newest first, among equals.
    const sorted = facts.map((f) => ({ f, hits: hits(f) })).sort((a, b) => b.hits - a.hits);
    let room = want.size ? ROOM : 2 * ROOM;
    // One that there's a lot about leaves room for others.
    const most = facts.length > 1 ? room / 2 : room;
    const picked: string[] = [];
    let left = 0;
    for (const { f } of sorted) {
      const fits = f.length <= Math.min(room, most) ? f : shorten(f, Math.min(room, most), hits);
      if (fits !== f) left++;
      if (!fits) continue;
      room -= fits.length;
      picked.push(fits);
    }
    return [this.kept.about, picked.map((f) => `- ${f}`).join("\n"), left ? `(${left} more, or more about them. Ask about something specific to find them.)` : ""].filter(Boolean).join("\n\n");
  }

  /**
   * Offers facts to the phone. Facts about the same thing in one call go together. A correction replaces the one fact
   * that was waiting about it. When several were, they stay, because the phone would never hear of what it left out.
   * What the task sent and what a chat sent stay apart, because only the first can be saved without a yes.
   */
  offer(facts: unknown, { sync = false, asked = false } = {}): number {
    if (!Array.isArray(facts)) throw new HttpError(400, "Missing facts");
    const same = (a: Offered, b: Offered) => a.kind === b.kind && key(a.name) === key(b.name);
    /** Both, without what the first says already. */
    const both = (a: string, b: string) => [...lines(a), ...lines(b).filter((l) => !lines(a).some((k) => key(k) === key(l)))].join("\n");
    let sent = 0;
    const fresh: Offered[] = [];
    for (const f of facts as (Record<string, unknown> | null)[]) {
      const note = line(f?.note, 2000), kind = KINDS.find((k) => k === f?.kind) ?? "fact";
      const first = note.split(" ");
      const name = line(f?.name, 120) || first.slice(0, 6).join(" ") + (first.length > 6 ? "…" : "");
      if (!name) continue;
      sent++;
      const w: Offered = { id: randomUUID(), kind, name, note, at: Date.now(), ...(f?.corrects === true ? {} : { adds: true }), ...(sync ? { sync } : {}), ...(asked ? { asked } : {}) };
      const had = fresh.find((x) => same(x, w));
      if (!had) { fresh.push(w); continue; }
      had.note = both(had.note, w.note);
      if (!w.adds) delete had.adds;
    }
    if (!fresh.length) throw new HttpError(400, "Nothing to remember in that");
    let next = [...this.kept.waiting];
    for (const w of fresh) {
      // Word for word the same is nothing new to tell them about, so it keeps its number.
      const twin = next.find((x) => same(x, w) && x.note === w.note && x.adds === w.adds);
      if (twin) { next = next.map((x) => (x === twin ? { ...w, id: x.id, ...(x.asked ? { asked: true } : {}) } : x)); continue; }
      const had = next.filter((x) => same(x, w) && x.sync === w.sync), known = had.flatMap((x) => lines(x.note));
      if (!w.adds && had.length === 1 && known.length < 2) { next = next.map((x) => (x === had[0] ? w : x)); continue; }
      // What's waiting stays as it is, because the phone goes by when it came. Only what's new goes with it.
      const more = w.adds && !w.asked && had.length ? lines(w.note).filter((l) => !known.some((k) => key(k) === key(l))) : [w.note];
      if (more.length) next.push({ ...w, note: more.join("\n") });
    }
    if (next.length > MOST_WAITING) throw new HttpError(409, "Too much is waiting on their iPhone already. They can keep or drop it there first");
    this.save({ ...this.kept, waiting: next });
    for (const w of this.watchers) w({ type: "memory", waiting: next.length });
    return sent;
  }

  private save(next: Kept) {
    this.kept = next;
    if (!this.file) return;
    if (!next.facts && !next.waiting.length && !next.code) return rmSync(this.file, { force: true });
    writeFileSync(`${this.file}.new`, JSON.stringify(next), { mode: 0o600 });
    renameSync(`${this.file}.new`, this.file);
  }
}
