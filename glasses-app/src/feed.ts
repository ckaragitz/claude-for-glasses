import type {HudEvent, Phase, StepIcon} from './relay';

export type Step = {
  id: string;
  icon: StepIcon;
  label: string;
  detail?: string;
  status: 'running' | 'done' | 'failed';
};

export type Approval = {id: string; tool: string; summary: string; action?: string; code?: string};

/** Everything the HUD shows for one Claude turn or agent run, folded from HUD events. */
export type Feed = {
  phase: Phase;
  phaseLabel: string;
  thinking: string;
  text: string;
  steps: Step[];
  sources: {title: string; domain: string; url: string}[];
  note?: string;
  approval?: Approval;
  error?: string;
  done: boolean;
  elapsedMs?: number;
  /** Increments on every streamed fragment; drives the spark's motion. */
  pulse: number;
};

export const emptyFeed = (phase: Phase = 'listening', phaseLabel = 'Ready'): Feed => ({
  phase,
  phaseLabel,
  thinking: '',
  text: '',
  steps: [],
  sources: [],
  done: false,
  pulse: 0,
});

export function reduceFeed(feed: Feed, e: HudEvent): Feed {
  switch (e.type) {
    case 'phase':
      return {
        ...feed,
        phase: e.phase,
        phaseLabel: e.label,
        // A new phase other than waiting means any approval was answered.
        approval: e.phase === 'waiting' ? feed.approval : undefined,
        done: e.phase === 'done' ? feed.done : false,
      };
    case 'thinking':
      return {...feed, thinking: feed.thinking + e.delta, pulse: feed.pulse + 1};
    case 'text':
      return {...feed, text: feed.text + e.delta, pulse: feed.pulse + 1};
    case 'step': {
      const status = e.status === 'start' ? 'running' : e.status === 'end' ? 'done' : 'failed';
      const existing = feed.steps.findIndex(s => s.id === e.id);
      if (existing >= 0) {
        const steps = feed.steps.slice();
        const prev = steps[existing]!;
        // Keep the original label ("Searching the web"), adopt the result label.
        steps[existing] = {
          ...prev,
          status,
          detail: e.status === 'start' ? (e.detail ?? prev.detail) : e.label === 'Done' ? prev.detail : e.label,
        };
        return {...feed, steps, pulse: feed.pulse + 1};
      }
      return {
        ...feed,
        steps: [...feed.steps, {id: e.id, icon: e.icon, label: e.label, detail: e.detail, status}],
        pulse: feed.pulse + 1,
      };
    }
    case 'approval':
      return {...feed, approval: {id: e.id, tool: e.tool, summary: e.summary, action: e.action, code: e.code}};
    case 'sources':
      return {...feed, sources: e.items};
    case 'note':
      return {...feed, note: e.text};
    case 'done':
      return {...feed, done: true, elapsedMs: e.elapsedMs, approval: undefined};
    case 'error':
      return {...feed, error: e.message, phase: 'error', phaseLabel: 'Error'};
  }
}

export const isBusy = (feed: Feed) =>
  !feed.done && !feed.error && feed.phase !== 'listening' && feed.phase !== 'done';
