// Finds the project someone means when its name wasn't heard exactly right: "photo glass cloud" is PhotoGlassesClaude.
// The phone does the same in OnTheirComputer.swift.

interface Named { name: string }

/** Words for what a project is, not which one. */
const KINDS = new Set(["the", "my", "a", "of", "in", "called", "named", "project", "folder", "repo", "repository", "directory", "codebase", "app"]);

/** The words in a name the way people say them: PhotoBook and photo-book are both "photo book". */
export function spoken(s: string): string[] {
  return s.replace(/([a-z0-9])([A-Z])/g, "$1 $2").toLowerCase().replace(/['’]/g, "").split(/[^a-z0-9]+/).filter(Boolean)
    .map((w) => (["cloud", "cloth", "clod", "clot", "claud", "clawed", "clawd", "claus", "clause", "clyde"].includes(w) ? "claude" : w));
}

/** "Glass" for "glasses": speech recognition drops endings. */
function alike(a: string, b: string): boolean {
  return a === b || (Math.min(a.length, b.length) >= 4 && Math.abs(a.length - b.length) <= 2 && (a.startsWith(b) || b.startsWith(a)));
}

/** The one a phrase means, if most of the words fit one of them best. */
export function nearest<P extends Named>(phrase: string, projects: P[]): P | undefined {
  const said = spoken(phrase).filter((w) => !KINDS.has(w));
  const scored = projects.flatMap((p) => {
    const name = spoken(p.name).filter((w) => !KINDS.has(w));
    if (name.length && name.join("") === said.join("")) return [{ p, score: 2 }];
    const hit = name.filter((n) => said.some((s) => alike(n, s))).length / name.length;
    const back = said.filter((s) => name.some((n) => alike(n, s))).length / said.length;
    return hit > 0.6 && back > 0.6 ? [{ p, score: hit + back }] : [];
  });
  const best = Math.max(...scored.map((s) => s.score));
  const top = scored.filter((s) => s.score === best);
  // Two by the same name: the wearer's own names come first.
  return new Set(top.map((s) => spoken(s.p.name).join(" "))).size === 1 ? top[0]!.p : undefined;
}

/** The project a request names: "what's in the photo book folder", or "in photo book, fix the cover". */
export function meant<P extends Named>(request: string, projects: P[]): P | undefined {
  const t = spoken(request).join(" ");
  for (const m of t.matchAll(/\b(?:in|for|on|of|about|inside|into|at|open) (?:the |my )?((?:[a-z0-9]+ ){1,6}?)(?:project|folder|repo|repository|directory|codebase|app)\b/g)) {
    const hit = nearest(m[1]!, projects);
    if (hit) return hit;
  }
  // With nothing to say it's a project, a name counts at the start, when it has two words or more.
  const words = /^(?:in|for|on) (?:the |my )?(.+)$/.exec(t)?.[1]?.split(" ") ?? [];
  return projects.filter((p) => {
    const name = spoken(p.name);
    return name.length > 1 && words.length > name.length && name.every((n, i) => alike(n, words[i]!));
  }).sort((a, b) => b.name.length - a.name.length)[0];
}
