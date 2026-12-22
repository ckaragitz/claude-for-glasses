// A scripted Claude Code for demos and tests (CODE_SERVER_MOCK=1). No account needed.
import type { Runner, TurnRequest } from "./runner.ts";
import { describeTool } from "./events.ts";

const sleep = (ms: number, signal: AbortSignal) =>
  new Promise<void>((resolve, reject) => {
    const t = setTimeout(resolve, ms);
    signal.addEventListener("abort", () => { clearTimeout(t); reject(new Error("aborted")); }, { once: true });
  });

export class MockRunner implements Runner {
  constructor(private speed = 1) {}

  async turn(req: TurnRequest): Promise<{ stopReason: string }> {
    const wait = (ms: number) => sleep(ms * this.speed, req.signal);
    const tool = async (id: string, name: string, input: Record<string, unknown>, ask = false) => {
      const d = describeTool(name, input);
      req.emit({ type: "phase", phase: "working", label: d.label });
      req.emit({ type: "step", id, status: "start", icon: d.icon, label: d.label, ...(d.detail ? { detail: d.detail } : {}) });
      if (ask && !(await req.decide({ id, tool: name, input }))) {
        req.emit({ type: "step", id, status: "error", icon: "check", label: "Step failed" });
        return false;
      }
      await wait(350);
      req.emit({ type: "step", id, status: "end", icon: "check", label: "Done" });
      return true;
    };
    try {
      req.emit({ type: "phase", phase: "thinking", label: req.resume ? "Picking up where you left off" : "Starting Claude Code" });
      await wait(300);
      await tool(`${req.sessionId}-1`, "Grep", { pattern: "parseDate" });
      await tool(`${req.sessionId}-2`, "Read", { file_path: `${req.cwd}/src/dates.ts` });
      await tool(`${req.sessionId}-3`, "Edit", { file_path: `${req.cwd}/src/dates.ts` });
      if (/ask me/i.test(req.prompt)) {
        const answer = await req.ask({ question: "Which date library should I use?", options: ["Temporal", "date-fns"] });
        req.emit({ type: "note", text: `Going with ${answer}` });
      }
      const ran = await tool(`${req.sessionId}-4`, "Bash", { command: "npm test", description: "Run the tests" }, true);
      req.emit({ type: "phase", phase: "writing", label: "Writing" });
      const text = ran
        ? "**Fixed it.** `parseDate` treated midnight UTC as the day before.\n- Edited `src/dates.ts`\n- All 42 tests pass"
        : "I made the fix in `src/dates.ts`, but **didn't run the tests** because you said no.";
      for (const w of text.split(/(?<= )/)) {
        req.emit({ type: "text", text: w });
        await wait(25);
      }
      return { stopReason: "end_turn" };
    } catch {
      return { stopReason: "interrupted" };
    }
  }
}
