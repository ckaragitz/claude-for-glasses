import { setTimeout as sleep } from "node:timers/promises";
import type { HudEvent, HudSink } from "./hud.ts";
import { createRun, type Run, type RunController, titleFor } from "./runs.ts";

/**
 * Mock mode: realistic, scripted Claude streams with real-feeling timing, so
 * the glasses UI, the Android companion and the simulator can be exercised end
 * to end without an API key. MOCK_SPEED=10 makes everything 10x faster (tests).
 */
const SPEED = Number(process.env.MOCK_SPEED ?? 1) || 1;
const wait = (ms: number, signal?: AbortSignal) => sleep(ms / SPEED, undefined, { signal });

type Script = {
  thinking: string[];
  search?: { query: string; results: number; sources: { title: string; domain: string }[] };
  answer: string;
};

const SCRIPTS: { match: RegExp; script: Script }[] = [
  {
    match: /weather|rain|umbrella|temperature|forecast/i,
    script: {
      thinking: ["The wearer wants today's forecast. ", "I'll check a current source and give the key numbers."],
      search: {
        query: "weather forecast today",
        results: 8,
        sources: [
          { title: "Hourly forecast", domain: "weather.gov" },
          { title: "10-day forecast", domain: "weather.com" },
        ],
      },
      answer:
        "**Mostly sunny, 64°F** right now, peaking at 71° around 3 PM.\n\n- Rain: under 10% until tonight\n- Wind: light, 5 mph\n\nNo umbrella needed.",
    },
  },
  {
    match: /score|game|won|playing tonight/i,
    script: {
      thinking: ["Looking for the latest result. ", "Scores change fast, so I'll search."],
      search: {
        query: "final score last night",
        results: 6,
        sources: [
          { title: "Box score", domain: "espn.com" },
          { title: "Recap", domain: "apnews.com" },
        ],
      },
      answer:
        "They won 27–20. The go-ahead touchdown came with 2:14 left, and the defense held on a fourth-down stop to seal it.",
    },
  },
  {
    match: /code|python|javascript|script|function|regex|command|terminal/i,
    script: {
      thinking: ["A small code example will answer this best. ", "Keeping it short enough to read on the display."],
      answer:
        "Here's a **one-liner** that finds your 5 biggest files:\n\n```shell\ndu -ah . | sort -rh | head -5\n```\n\n`du` measures sizes, `sort -rh` puts the largest first.",
    },
  },
  {
    match: /story|explain|plan|how does|why/i,
    script: {
      thinking: [
        "This is a request for something a bit longer. ",
        "I'll keep the paragraphs short so it reads well on the display, ",
        "and lead with the core idea.",
      ],
      answer:
        "Short version: it works by trading a little energy now for a lot of convenience later.\n\nThink of it like a battery for effort. You do the hard part once, store the result, and draw on it whenever you need it.\n\nWant me to go deeper on any part?",
    },
  },
];

const DEFAULT_SCRIPT: Script = {
  thinking: ["Parsing the question. ", "A direct answer works best here."],
  answer:
    "Happy to help. I'm running in demo mode right now, so this is a sample answer. Once the relay has a Claude API key, you'll get live answers right here.",
};

function pickScript(text: string): Script {
  return SCRIPTS.find((s) => s.match.test(text))?.script ?? DEFAULT_SCRIPT;
}

/** Stream text in word-sized chunks at roughly model speed. */
async function streamText(text: string, emit: (e: HudEvent) => void, signal?: AbortSignal) {
  const chunks = text.match(/\S+\s*|\n+/g) ?? [text];
  for (const c of chunks) {
    emit({ type: "text", delta: c });
    await wait(28 + Math.random() * 30, signal);
  }
}

export async function runMockChatTurn(
  userText: string,
  emit: HudSink,
  signal: AbortSignal,
): Promise<void> {
  const started = Date.now();
  const s = pickScript(userText);
  emit({ type: "phase", phase: "thinking", label: "Thinking" });
  await wait(450, signal);
  for (const t of s.thinking) {
    emit({ type: "thinking", delta: t });
    await wait(380, signal);
  }
  if (s.search) {
    emit({ type: "phase", phase: "searching", label: "Searching the web" });
    emit({ type: "step", id: "mock_search", status: "start", icon: "search", label: "Searching the web", detail: s.search.query });
    await wait(1300, signal);
    emit({ type: "step", id: "mock_search", status: "end", icon: "search", label: `Found ${s.search.results} results` });
    emit({
      type: "sources",
      items: s.search.sources.map((x) => ({ ...x, url: `https://${x.domain}/` })),
    });
    await wait(300, signal);
  }
  emit({ type: "phase", phase: "writing", label: "Answering" });
  await streamText(s.answer, emit, signal);
  emit({ type: "phase", phase: "done", label: "Done" });
  emit({
    type: "done",
    stopReason: "end_turn",
    usage: { inputTokens: 1840, outputTokens: 96 },
    elapsedMs: Date.now() - started,
  });
}

/* ------------------------------------------------------------------------ */
/* Mock Managed Agents run                                                   */
/* ------------------------------------------------------------------------ */

type AgentStep = { icon: "search" | "globe" | "terminal" | "file" | "pencil" | "code"; label: string; detail?: string; ms: number; ask?: boolean };

function agentPlan(task: string): { steps: AgentStep[]; report: string } {
  if (/research|compare|find|best|look up|look into/i.test(task)) {
    return {
      steps: [
        { icon: "search", label: "Searching the web", detail: task.slice(0, 40), ms: 1600 },
        { icon: "globe", label: "Reading a page", detail: "consumerreports.org", ms: 1800 },
        { icon: "globe", label: "Reading a page", detail: "wirecutter.com", ms: 1500 },
        { icon: "terminal", label: "Running a command", detail: "python compare.py", ms: 1400 },
        { icon: "pencil", label: "Writing a file", detail: "summary.md", ms: 1100 },
      ],
      report:
        "Done. Top pick: the mid-range model. It matches the premium one on every test that matters and costs $120 less.\n\nRunner-up is the budget option if size matters more than battery. Full comparison saved to summary.md.",
    };
  }
  return {
    steps: [
      { icon: "file", label: "Reading a file", detail: "README.md", ms: 1200 },
      { icon: "search", label: "Searching files", detail: "TODO", ms: 1000 },
      { icon: "pencil", label: "Editing a file", detail: "app.ts", ms: 1500 },
      { icon: "terminal", label: "Running a command", detail: "npm test", ms: 2000, ask: true },
      { icon: "terminal", label: "Running a command", detail: "git commit -m \"Fix\"", ms: 1200 },
    ],
    report:
      "**All set.** The date parser was dropping time zones.\n\n- Fixed `parseDate` in app.ts\n- Added 2 tests, all **48 pass**\n- Committed on branch `fix-date-parser`\n\nReady for your review.",
  };
}

class MockAgent implements RunController {
  private approval?: { id: string; resolve: (allow: boolean) => void };
  private stopped = false;

  constructor(private readonly run: Run) {}

  async go(task: string): Promise<void> {
    const emit = this.run.emit;
    const started = Date.now();
    this.run.sessionId = `sesn_mock_${this.run.id.slice(4)}`;
    emit({ type: "phase", phase: "thinking", label: "Starting agent" });
    await wait(900);
    emit({ type: "phase", phase: "thinking", label: "Planning" });
    await wait(1100);
    const plan = agentPlan(task);
    for (const [i, step] of plan.steps.entries()) {
      if (this.stopped) return;
      const id = `mock_step_${i}`;
      emit({ type: "phase", phase: step.icon === "search" || step.icon === "globe" ? "searching" : "working", label: step.label });
      emit({ type: "step", id, status: "start", icon: step.icon, label: step.label, detail: step.detail });
      if (step.ask) {
        const allow = await this.ask(id, `${step.label}: ${step.detail ?? ""}`);
        if (!allow) {
          emit({ type: "step", id, status: "error", icon: "check", label: "Skipped" });
          continue;
        }
        emit({ type: "phase", phase: "working", label: step.label });
      }
      await wait(step.ms);
      emit({ type: "step", id, status: "end", icon: "check", label: "Done" });
      emit({ type: "phase", phase: "thinking", label: "Thinking" });
      await wait(500);
    }
    if (this.stopped) return;
    emit({ type: "phase", phase: "writing", label: "Reporting back" });
    await streamText(plan.report, emit);
    emit({ type: "phase", phase: "done", label: "Done" });
    emit({ type: "done", stopReason: "end_turn", elapsedMs: Date.now() - started });
  }

  private ask(id: string, summary: string): Promise<boolean> {
    this.run.emit({ type: "approval", id, tool: "bash", summary, action: "Run a command", code: summary.replace(/^[^:]*:\s*/, "") });
    this.run.emit({ type: "phase", phase: "waiting", label: "Needs your OK" });
    return new Promise((resolve) => {
      this.approval = { id, resolve };
    });
  }

  async decide(approvalId: string, allow: boolean): Promise<void> {
    if (this.approval?.id === approvalId) {
      this.approval.resolve(allow);
      this.approval = undefined;
      this.run.emit({ type: "phase", phase: "working", label: allow ? "Approved" : "Denied" });
    }
  }

  async interrupt(): Promise<void> {
    this.stopped = true;
    this.approval?.resolve(false);
    this.run.emit({ type: "note", text: "Stopped by you" });
    this.run.emit({ type: "phase", phase: "done", label: "Stopped" });
    this.run.emit({ type: "done", stopReason: "interrupted", elapsedMs: 0 });
  }

  async sendMessage(text: string): Promise<void> {
    this.stopped = false;
    void this.go(text);
  }
}

export function startMockAgentRun(task: string): Run {
  const run = createRun(titleFor(task));
  const agent = new MockAgent(run);
  run.controller = agent;
  void agent.go(task);
  return run;
}
