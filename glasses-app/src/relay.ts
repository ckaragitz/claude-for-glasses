/**
 * Client for the Claude for Glasses relay. Speaks the HUD event protocol
 * (see relay/src/hud.ts). The glasses never hold a Claude API key: only the
 * relay URL and a relay token, set once via the add-to-glasses link
 * (?relay=https://...&token=...) and remembered on the glasses.
 */

export type Phase =
  | 'listening'
  | 'thinking'
  | 'searching'
  | 'working'
  | 'writing'
  | 'waiting'
  | 'done'
  | 'error';

export type StepIcon = 'search' | 'globe' | 'terminal' | 'file' | 'pencil' | 'code' | 'sparkle' | 'check';

export type HudEvent =
  | {type: 'phase'; phase: Phase; label: string}
  | {type: 'thinking'; delta: string}
  | {type: 'text'; delta: string}
  | {type: 'step'; id: string; status: 'start' | 'end' | 'error'; icon: StepIcon; label: string; detail?: string}
  | {type: 'approval'; id: string; tool: string; summary: string; action?: string; code?: string}
  | {type: 'sources'; items: {title: string; domain: string; url: string}[]}
  | {type: 'note'; text: string}
  | {type: 'done'; stopReason: string; usage?: {inputTokens: number; outputTokens: number}; elapsedMs: number}
  | {type: 'error'; message: string; retryable: boolean};

export type RunStatus = 'starting' | 'running' | 'waiting' | 'idle' | 'failed' | 'stopped';

export type RunSummary = {
  id: string;
  title: string;
  status: RunStatus;
  createdAt: number;
  updatedAt: number;
  lastLine: string;
  sessionId?: string;
};

export type Health = {ok: boolean; mode: 'mock' | 'live'; model: string; agents: boolean; authRequired: boolean};

const STORAGE_KEY = 'claude-glasses.relay';

type RelaySettings = {url: string; token: string};

function loadSettings(): RelaySettings {
  const params = new URLSearchParams(window.location.search);
  const fromUrl = params.get('relay');
  const tokenFromUrl = params.get('token');
  let saved: RelaySettings = {url: '', token: ''};
  try {
    saved = {...saved, ...(JSON.parse(window.localStorage.getItem(STORAGE_KEY) ?? '{}') as RelaySettings)};
  } catch {
    // Ignore unreadable settings; fall back to defaults.
  }
  // A link can point the app somewhere new, but the saved token only ever goes to the relay it was for.
  const moved = fromUrl !== null && fromUrl.replace(/\/$/, '') !== saved.url;
  const next = {
    url: (fromUrl ?? saved.url ?? '').replace(/\/$/, ''),
    token: tokenFromUrl ?? (moved ? '' : (saved.token ?? '')),
  };
  if (fromUrl || tokenFromUrl) {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(next));
    // Keep the token out of the visible URL and history.
    params.delete('relay');
    params.delete('token');
    const query = params.toString();
    window.history.replaceState(window.history.state, '', window.location.pathname + (query ? `?${query}` : ''));
  }
  return next;
}

const settings = loadSettings();

function endpoint(path: string): string {
  // Same-origin by default (relay serving the built app), or the configured relay.
  return `${settings.url}${path}`;
}

function headers(json = false): HeadersInit {
  const h: Record<string, string> = {};
  if (settings.token) h.authorization = `Bearer ${settings.token}`;
  if (json) h['content-type'] = 'application/json';
  return h;
}

export class RelayError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message);
  }
}

async function request<T>(method: string, path: string, body?: unknown): Promise<T> {
  const res = await fetch(endpoint(path), {
    method,
    headers: headers(body !== undefined),
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!res.ok) {
    let message = `Relay error ${res.status}`;
    if (res.status === 401) message = 'This relay needs a token';
    try {
      const data = (await res.json()) as {detail?: unknown; error?: unknown};
      if (typeof data.detail === 'string') message = data.detail;
    } catch {
      // Body was not JSON.
    }
    throw new RelayError(message, res.status);
  }
  return (await res.json()) as T;
}

/** Read an SSE response body and hand each HUD event to `onEvent`. */
async function readEvents(res: Response, onEvent: (e: HudEvent) => void): Promise<void> {
  if (!res.ok || !res.body) {
    throw new RelayError(res.status === 401 ? 'This relay needs a token' : `Relay error ${res.status}`, res.status);
  }
  const reader = res.body.getReader();
  const decoder = new TextDecoder();
  let buffer = '';
  for (;;) {
    const {value, done} = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, {stream: true});
    let boundary = buffer.indexOf('\n\n');
    while (boundary >= 0) {
      const frame = buffer.slice(0, boundary);
      buffer = buffer.slice(boundary + 2);
      const data = frame
        .split('\n')
        .filter(line => line.startsWith('data: '))
        .map(line => line.slice(6))
        .join('\n');
      if (data) onEvent(JSON.parse(data) as HudEvent);
      boundary = buffer.indexOf('\n\n');
    }
  }
}

export const relay = {
  health: () => request<Health>('GET', '/api/health'),

  async chat(conversationId: string, text: string, onEvent: (e: HudEvent) => void, signal: AbortSignal) {
    const res = await fetch(endpoint('/api/chat'), {
      method: 'POST',
      headers: headers(true),
      body: JSON.stringify({conversationId, text}),
      signal,
    });
    await readEvents(res, onEvent);
  },

  resetChat: (conversationId: string) => request<{ok: boolean}>('POST', '/api/chat/reset', {conversationId}),

  listRuns: () => request<{runs: RunSummary[]}>('GET', '/api/runs'),
  startRun: (task: string) => request<{run: RunSummary}>('POST', '/api/runs', {task}),
  interrupt: (id: string) => request<{run: RunSummary}>('POST', `/api/runs/${id}/interrupt`),
  followUp: (id: string, text: string) => request<{run: RunSummary}>('POST', `/api/runs/${id}/message`, {text}),
  decide: (id: string, approvalId: string, allow: boolean) =>
    request<{run: RunSummary}>('POST', `/api/runs/${id}/decision`, {approvalId, allow}),

  /** Follow a run's events (history replays first). Resolves when the stream ends. */
  async followRun(id: string, onEvent: (e: HudEvent) => void, signal: AbortSignal) {
    const res = await fetch(endpoint(`/api/runs/${id}/events`), {headers: headers(), signal});
    await readEvents(res, onEvent);
  },
};
