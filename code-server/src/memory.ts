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
/** Something Claude wants to add, or a correction when the phone knows one of that kind and name. */
export interface Offered { id: string; kind: Kind; name: string; note: string; at: number; sync?: true; asked?: true }
interface Kept { about?: string; facts?: string[]; saves?: boolean; code?: string; waiting: Offered[] }

/** Small enough to give Claude all of it: about 5,000 tokens. */
const ROOM = 20_000;
const MOST_WAITING = 1000;

const line = (v: unknown, most: number) => (typeof v === "string" ? [...v.replace(/\s+/g, " ").trim()].slice(0, most).join("") : "");
const key = (s: string) => s.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");
const words = (s: string) => new Set(s.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter((w) => w.length > 2));

export class Memory {
  private kept: Kept = { waiting: [] };
  private watchers = new Set<(e: { type: "memory"; waiting: number }) => void>();

  /** Without a file it lasts as long as the server does. */
  constructor(private file?: string) {
    if (!file) return;
    try {
      const k = JSON.parse(readFileSync(file, "utf8")) as Partial<Kept>;
      this.kept = { ...(Array.isArray(k.facts) ? { facts: k.facts.map(String), about: String(k.about ?? ""), saves: k.saves === true, ...(k.saves === true && typeof k.code === "string" ? { code: k.code } : {}) } : {}), waiting: Array.isArray(k.waiting) ? k.waiting : [] };
    } catch { /* nothing yet, or damaged: the phone sends its copy again */ }
  }

  get shared() { return this.kept.facts !== undefined; }
  get waiting(): Offered[] { return this.kept.waiting; }
  /** The phone saves what the daily task sends without asking. */
  get saves() { return this.kept.saves === true; }

  // For the phone -------------------------------------------------------------

  /** Replaces the copy with what the phone knows now. */
  share(about: unknown, facts: unknown, saves: unknown = false) {
    if (!Array.isArray(facts)) throw new HttpError(400, "Missing facts");
    // Turning it off ends what the task may do. The next one gets a new code.
    const { code, ...kept } = this.kept;
    this.save({ ...kept, ...(saves === true && code ? { code } : {}), about: typeof about === "string" ? about.trim().slice(0, 8000) : "", facts: facts.map((f) => line(f, 4000)).filter(Boolean), saves: saves === true });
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
    const { facts } = this.kept;
    if (!facts) return undefined;
    const want = words(about);
    const hits = (f: string) => [...words(f)].filter((w) => want.has(w)).length;
    // Sorting keeps the phone's order, newest first, among equals.
    const sorted = facts.map((f) => ({ f, hits: hits(f) })).sort((a, b) => b.hits - a.hits);
    let room = ROOM;
    const picked: string[] = [];
    for (const { f } of sorted) {
      if ((room -= f.length) < 0) break;
      picked.push(f);
    }
    const left = facts.length - picked.length;
    return [this.kept.about, picked.map((f) => `- ${f}`).join("\n"), left ? `(${left} more. Ask about something specific to find them.)` : ""].filter(Boolean).join("\n\n");
  }

  /** Offers facts to the phone. Saying something about the same thing again replaces what was waiting. */
  offer(facts: unknown, { sync = false, asked = false } = {}): number {
    if (!Array.isArray(facts)) throw new HttpError(400, "Missing facts");
    const fresh = facts.flatMap((f: Record<string, unknown> | null): Offered[] => {
      const note = line(f?.note, 2000), kind = KINDS.find((k) => k === f?.kind) ?? "fact";
      const first = note.split(" ");
      const name = line(f?.name, 120) || first.slice(0, 6).join(" ") + (first.length > 6 ? "…" : "");
      return name ? [{ id: randomUUID(), kind, name, note, at: Date.now(), ...(sync ? { sync } : {}), ...(asked ? { asked } : {}) }] : [];
    });
    if (!fresh.length) throw new HttpError(400, "Nothing to remember in that");
    const same = (a: Offered) => `${a.kind} ${key(a.name)}`;
    const next = new Map(this.kept.waiting.map((w) => [same(w), w]));
    for (const w of fresh) {
      const had = next.get(same(w));
      // Word for word the same is nothing new to tell them about.
      next.set(same(w), had?.note === w.note ? { ...w, id: had.id, ...(had.asked ? { asked: true } : {}) } : w);
    }
    if (next.size > MOST_WAITING) throw new HttpError(409, "Too much is waiting on their iPhone already. They can keep or drop it there first");
    this.save({ ...this.kept, waiting: [...next.values()] });
    for (const w of this.watchers) w({ type: "memory", waiting: next.size });
    return fresh.length;
  }

  private save(next: Kept) {
    this.kept = next;
    if (!this.file) return;
    if (!next.facts && !next.waiting.length && !next.code) return rmSync(this.file, { force: true });
    writeFileSync(`${this.file}.new`, JSON.stringify(next), { mode: 0o600 });
    renameSync(`${this.file}.new`, this.file);
  }
}
