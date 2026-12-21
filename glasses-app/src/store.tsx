import {createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode} from 'react';
import {emptyFeed, reduceFeed, type Feed} from './feed';
import {relay, type Health, type RunSummary} from './relay';

const IDLE_RESET_MS = 15 * 60 * 1000;
/** Network reconnect backoff for a dropped run stream (not a UI timing). */
const RECONNECT_MS = 2000;

function newConversationId() {
  return `glasses-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
}

type Store = {
  health?: Health;
  healthError?: string;
  /** The current spoken question and Claude's streaming answer. */
  prompt: string;
  chat: Feed;
  ask(text: string): void;
  newChat(): void;
  /** Managed Agents runs. */
  runs: RunSummary[];
  refreshRuns(): Promise<void>;
  startRun(task: string): Promise<RunSummary>;
};

const StoreContext = createContext<Store | null>(null);

export function StoreProvider({children}: {children: ReactNode}) {
  const [health, setHealth] = useState<Health>();
  const [healthError, setHealthError] = useState<string>();
  const [prompt, setPrompt] = useState('');
  const [chat, setChat] = useState<Feed>(() => emptyFeed());
  const [runs, setRuns] = useState<RunSummary[]>([]);
  const conversation = useRef(newConversationId());
  const lastAsk = useRef(0);
  const inflight = useRef<AbortController | null>(null);

  useEffect(() => {
    relay
      .health()
      .then(setHealth)
      .catch(() => setHealthError('Relay unreachable'));
    return () => inflight.current?.abort();
  }, []);

  const ask = useCallback((text: string) => {
    const question = text.trim();
    if (!question) return;
    // A fresh conversation after a long pause, so old context does not leak in.
    if (Date.now() - lastAsk.current > IDLE_RESET_MS) conversation.current = newConversationId();
    lastAsk.current = Date.now();
    inflight.current?.abort();
    const controller = new AbortController();
    inflight.current = controller;
    setPrompt(question);
    setChat(emptyFeed('thinking', 'Thinking'));
    relay
      .chat(conversation.current, question, e => setChat(f => reduceFeed(f, e)), controller.signal)
      .then(() => setChat(f => (f.done || f.error ? f : {...f, done: true, phase: 'done', phaseLabel: 'Done'})))
      .catch((err: unknown) => {
        if (controller.signal.aborted) return;
        setChat(f => ({...f, error: err instanceof Error ? err.message : 'Connection lost', phase: 'error', phaseLabel: 'Error'}));
      });
  }, []);

  const newChat = useCallback(() => {
    inflight.current?.abort();
    void relay.resetChat(conversation.current).catch(() => undefined);
    conversation.current = newConversationId();
    setPrompt('');
    setChat(emptyFeed());
  }, []);

  const refreshRuns = useCallback(async () => {
    const {runs: list} = await relay.listRuns();
    setRuns(list);
  }, []);

  const startRun = useCallback(async (task: string) => {
    const {run} = await relay.startRun(task);
    setRuns(list => [run, ...list.filter(r => r.id !== run.id)]);
    return run;
  }, []);

  const value = useMemo<Store>(
    () => ({health, healthError, prompt, chat, ask, newChat, runs, refreshRuns, startRun}),
    [health, healthError, prompt, chat, ask, newChat, runs, refreshRuns, startRun],
  );
  return <StoreContext.Provider value={value}>{children}</StoreContext.Provider>;
}

export function useStore(): Store {
  const store = useContext(StoreContext);
  if (!store) throw new Error('useStore must be used inside StoreProvider');
  return store;
}

/** True while the page is visible; streams and polling pause when hidden. */
export function usePageVisible(): boolean {
  const [visible, setVisible] = useState(() => document.visibilityState !== 'hidden');
  useEffect(() => {
    const onChange = () => setVisible(document.visibilityState !== 'hidden');
    document.addEventListener('visibilitychange', onChange);
    return () => document.removeEventListener('visibilitychange', onChange);
  }, []);
  return visible;
}

/** Follow one agent run's live events while the screen is visible. */
export function useRunFeed(runId: string | undefined): Feed {
  const [feed, setFeed] = useState<Feed>(() => emptyFeed('thinking', 'Connecting'));
  const visible = usePageVisible();
  useEffect(() => {
    if (!runId || !visible) return;
    const controller = new AbortController();
    let retry: ReturnType<typeof setTimeout> | undefined;
    const connect = () => {
      // History replays on every connection, so rebuild from scratch.
      setFeed(emptyFeed('thinking', 'Connecting'));
      relay
        .followRun(runId, e => setFeed(f => reduceFeed(f, e)), controller.signal)
        .catch(() => undefined)
        .finally(() => {
          if (!controller.signal.aborted) retry = setTimeout(connect, RECONNECT_MS);
        });
    };
    connect();
    return () => {
      controller.abort();
      if (retry) clearTimeout(retry);
    };
  }, [runId, visible]);
  return feed;
}
