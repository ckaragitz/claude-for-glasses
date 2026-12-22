# Claude Code server (optional Code mode)

This server lets the glasses drive **your own Claude Code**. It runs Claude Code
through the official [Claude Agent SDK](https://code.claude.com/docs/en/agent-sdk/overview),
signed in with your Claude plan, and gives the iPhone app a small API: list
sessions, start one, follow it live, approve steps, send follow-ups.

Run it in one of two places, or both:

| | **Your Mac** | **An always-on VM** (Google Cloud) |
| --- | --- | --- |
| Good for | "I walked away from my desk and had an idea" | New sessions any time, laptop closed |
| Sees your keyboard sessions | Yes. It lists your recent Claude Code sessions and can pick any of them up. | Only sessions started on the VM |
| Projects | Your real folders (`CODE_ROOTS`, default `~/code`) | Repos it clones from GitHub (`owner/repo`) |
| Sign-in | Your existing `claude` sign-in | `claude` sign-in on the VM (or `claude setup-token`) |

The phone only ever holds this server's **pairing token**. Your Claude sign-in
stays on the machine running Claude Code.

## What the glasses can do with it

- **Start a session**: "Code: in claude-for-glasses, figure out why the intro clip
  stutters." It picks the project you named (or one whose name is in the task),
  then runs Claude Code there with your `CLAUDE.md`, settings and tools.
- **Pick up a keyboard session**: the list shows your recent Claude Code
  sessions. Choose one and say the follow-up. It continues that conversation with
  all its context.
- **Approve steps**: anything Claude Code would normally ask you about appears as
  an Allow / Deny card. Auto mode allows everything.
- **Stop** a run at any time.

One thing to know: picking up a session that's still open in a terminal
continues it *from the glasses*. The open terminal won't show that new work
live. Back at your desk, run `claude --resume <id>`, or pick it in `/resume`,
to see everything.

## Run it on your Mac

```bash
cd code-server && CODE_ROOTS=~/code ./deploy/mac/install.sh
```

This installs a login item that keeps the server running and generates a pairing
token in `~/.claude-code-server.env`. It listens only on `127.0.0.1`. To reach it
from your phone privately, use [Tailscale](https://tailscale.com):

```bash
tailscale serve --bg 8787
```

Then in the iPhone app, go to **Settings → Code mode → My Claude Code**. Enter
your Mac's Tailscale HTTPS address and the token the installer printed.

## Run it on Google Cloud

```bash
cd code-server/deploy/gcp && PROJECT=<your-project> ./create-vm.sh
```

This creates a small Debian VM with no public IP. On first boot it installs
Node, Claude Code, Tailscale and this server. No secrets are passed in VM
metadata.

### Finish on the VM

```bash
gcloud compute ssh claude-code --project <your-project> --zone us-west1-b --tunnel-through-iap
```

```bash
sudo tailscale up && sudo tailscale serve --bg 8787
```

```bash
sudo -u claude claude
```

That last command signs in to Claude Code as the `claude` user. Follow the
prompts, then type `/exit`.

Add the secrets the service reads. Use `sudo -u claude nano /etc/claude-code-server.env`:

```
CODE_SERVER_TOKEN=<openssl rand -hex 24>
GITHUB_TOKEN=<fine-grained token with access to the repos you want>
```

```bash
sudo systemctl restart claude-code-server && systemctl status claude-code-server
```

In the app, set **My Claude Code** to the VM's Tailscale address and that token.

## Settings

| Variable | Default | What it does |
| --- | --- | --- |
| `CODE_SERVER_TOKEN` | required | The pairing token the app sends. Use 24+ random bytes. |
| `CODE_ROOTS` | `~/code` | Comma-separated folders whose sub-folders are your projects. |
| `REPOS_DIR` | `~/glasses-repos` | Where `owner/repo` projects get cloned. |
| `GITHUB_TOKEN` | none | Lets it clone private repos. Sent as a header, never written to `.git/config`. |
| `CLAUDE_MODEL` | Claude Code's default | Model override. |
| `APPROVAL_TIMEOUT_S` | `180` | Seconds to wait for Allow / Deny before denying. |
| `HOST`, `PORT` | `127.0.0.1`, `8787` | Where it listens. Keep it on localhost and expose it with Tailscale. |
| `CODE_SERVER_MOCK` | off | `1` runs a scripted Claude Code for demos and tests. |

## API

All calls need `Authorization: Bearer <CODE_SERVER_TOKEN>`.

| Call | Does |
| --- | --- |
| `GET /v1/health` | Liveness check (no token needed) |
| `GET /v1/projects` | Project names it can work in |
| `GET /v1/sessions` | Recent sessions: started from the glasses, and from the keyboard |
| `POST /v1/sessions` `{prompt, project?, auto?}` | Start a session |
| `POST /v1/sessions/:id/messages` `{text, auto?}` | Follow up, or pick up a keyboard session |
| `GET /v1/sessions/:id/stream?after=<seq>` | Live events (SSE), resumable by sequence number |
| `POST /v1/sessions/:id/decisions` `{approvalId, allow}` | Answer an Allow / Deny |
| `POST /v1/sessions/:id/interrupt` | Stop the current turn |
| `DELETE /v1/sessions/:id` | Stop it and drop it from the glasses. The transcript stays. |

## Develop

```bash
npm install && npm test
```

```bash
CODE_SERVER_MOCK=1 npm run dev
```

Not verified here: the real Claude Code path (`ClaudeCodeRunner`). The tests
cover the API, approvals, follow-ups and the event mapping against a scripted
Claude Code and synthetic SDK messages. The first real run happens on your Mac
or VM.
