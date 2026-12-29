// Made-up Projects for the demo and for tests. They go through the same reports as real ones.
import { Boards, LEAD } from "./boards.ts";
import type { Pull } from "./pulls.ts";

const PULL = "https://github.com/example/photo-book/pull/12";
const wake = (thread: string | undefined, words: string, from?: "lead", project = "chan_demo") => `<wake reason="mention"><project id="${project}" type="project">${thread ? `<thread ts="${thread}">` : ""}${
  from ? "" : `<message trigger="true" from="human" trust="principal" author="You" id="cmsg_1">${words}</message>`}${thread ? "</thread>" : ""}</project></wake>${
  from ? `<coordinator-relay><relay from="coordinator" session="session_demolead"><note>${words}</note></relay></coordinator-relay>` : ""}`;

export function demoBoards(speed = Number(process.env.MOCK_SPEED ?? 1)): Boards {
  let clock = Date.now() - 40 * 60_000;
  let live = false;
  const boards = new Boards(undefined, { send: async (id, text) => { answer(id, text); } }, () => (live ? Date.now() : clock));
  const shop = new Set(["till", "keys", "cards"]);
  const seat = (id: string) => ({ session: `demo-${id}`, place: { cloud: `session_demo${id}`, name: shop.has(id) ? "shop-checkout" : "photo-book" } });
  let merge: Pull["state"] = "open";
  boards.pulls = async (url) => ({ url, number: 12, title: "Share albums by link", state: merge, checks: "passed", files: 6 });
  const use = (id: string, tool: string, input: Record<string, unknown>, output: unknown = "") => { boards.report({ ...seat(id), event: "PostToolUse", tool: `mcp__hearthbot__${tool}`, input, output }); clock += 60_000; };
  const start = (id: string, prompt: string) => { boards.report({ ...seat(id), event: "UserPromptSubmit", prompt }); clock += 30_000; };
  const stop = (id: string) => { boards.report({ ...seat(id), event: "Stop" }); clock += 30_000; };
  const list = (...steps: string[]) => ({ text: `Photo Book\n\n${steps.join("\n")}` });

  // A second project, where one thread wants an OK and another one stopped.
  start("till", wake(undefined, "Make paying quicker and safer.", undefined, "chan_shop"));
  for (const [id, title] of [["keys", "Sign in with passkeys"], ["cards", "Remember cards"]] as const) {
    use("till", "start_thread", { title, text: `${title}.` }, JSON.stringify({ thread_id: `cmsg_${id}`, session_id: `session_demo${id}` }));
    start(id, wake(`cmsg_${id}`, `${title}.`, "lead", "chan_shop"));
  }
  use("till", "post_message", { text: "Two threads are on it.", update_type: "progress" });
  stop("till");
  use("keys", "update_progress_checklist", list("✓ Plan the change", "✱ Change the database", "○ Test it"));
  boards.report({ ...seat("cards"), event: "StopFailure", kind: "unknown", message: "Claude has no access to the card-vault repository on GitHub." });

  start(LEAD, wake(undefined, "Get the photo book ready to print. Sharing should be a link, and blurry photos need a fix."));
  for (const [id, title] of [["blurry", "Fix blurry photos"], ["print", "Print preview"], ["share", "Share albums by link"], ["search", "Faster search"]] as const) {
    use(LEAD, "start_thread", { title, text: `${title}. Tell me what you decide, so the others know.` }, JSON.stringify({ thread_id: `cmsg_${id}`, session_id: `session_demo${id}` }));
    start(id, wake(`cmsg_${id}`, `${title}. Tell me what you decide, so the others know.`, "lead"));
  }
  use(LEAD, "post_message", { text: "Four threads are on it. I'll tell you when something needs you.", update_type: "progress" });
  stop(LEAD);
  use("search", "update_progress_checklist", list("✓ Measure the search now", "✓ Add an index", "✓ Test with 10,000 photos"));
  use("search", "post_message", { text: "Search takes 0.2 seconds now, also with 10,000 photos. It's merged.", update_type: "result" });
  use("search", "set_thread_resolved", { resolved: true });
  stop("search");
  use("share", "update_progress_checklist", list("✓ Make the link", "✓ Let people turn it off", "✓ Test it"));
  use("share", "message_coordinator", { text: "Links last 30 days. Print preview should show the album's link on the last page." });
  use("share", "post_message", {
    text: `You can share an album with a link now. It's ready for you to look at: ${PULL}`, update_type: "ready",
    attached_outputs: [{ kind: "frame", ref: "https://claude.ai/artifact/demo", title: "How sharing looks" }, { kind: "file", ref: "/mnt/project-files/links/link-rules.md" }],
  });
  stop("share");
  use(LEAD, "message_thread", { thread_id: "cmsg_print", text: "Put the album's link on the last page. It lasts 30 days." });
  use("print", "update_progress_checklist", list("✓ Draw one page", "✓ Turn the pages", "✱ Put the album's link on the last page", "○ Test on a small phone", "○ Ask you to look at it"));
  use("blurry", "update_progress_checklist", list("✓ Find out why they're blurry", "✱ Choose how to fix it", "○ Test with your photos"));
  use("blurry", "post_message", { text: "Old phones save photos too small. I can fix that in two ways.", update_type: "progress" });
  use("blurry", "request_decision", {
    question: "Should I sharpen the small photos, or leave them out of the book?", recommended: 0, update_type: "needs_you",
    options: [{ label: "Sharpen them", consequence: "They look better, and it takes a minute longer." }, { label: "Leave them out", consequence: "The book gets shorter." }],
  }, JSON.stringify({ message_id: "cmsg_card" }));
  stop("blurry");
  use(LEAD, "suggest_threads", { threads: [{ title: "Page numbers", summary: "Small, about one file" }, { title: "Test with 200 photos", summary: "Finds out where it gets slow" }] });
  live = true;
  void boards.checkPulls(0);
  void boards.permit({ session: "demo-keys", tool: "Bash", input: { command: "npm run db:migrate -- --env test", description: "Add a column for passkeys to the test database" } }, new AbortController().signal, 2 ** 31 - 1)
    .then((yes) => use("keys", "post_message", { text: yes ? "Thanks. The test database has the new column." : "Then I leave the database alone.", update_type: "progress" }));

  function answer(id: string, text: string) {
    const who = id.replace("session_demo", "");
    if (shop.has(who)) { boards.report({ ...seat(who), event: "UserPromptSubmit", prompt: text }); return; }
    const thread = who === LEAD ? undefined : `cmsg_${who}`;
    const later = (ms: number, then: () => void) => { setTimeout(then, ms / speed).unref(); };
    later(300, () => boards.report({ ...seat(who), event: "UserPromptSubmit", prompt: wake(thread, text.replaceAll("&", "&amp;").replaceAll("<", "&lt;")) }));
    later(1500, () => use(who, "post_message", { text: who === LEAD ? "Got it. I'll pass that on to the threads." : "Got it. I'm on it.", update_type: "progress" }));
    if (who === LEAD) later(2500, () => stop(who));
    if (who === "share" && /merge/i.test(text)) for (const [ms, state] of [[2000, "landing"], [6000, "merged"]] as const) later(ms, () => { merge = state; if (state === "landing") stop(who); void boards.checkPulls(0); });
  }
  return boards;
}
