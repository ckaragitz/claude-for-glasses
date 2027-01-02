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

- **Talk to the terminal you left open.** Start Claude Code with `claude-glasses` instead of `claude`. What you say lands in *that*
  session as you walk away, and it keeps going in the same window. This uses Claude Code
  [channels](https://code.claude.com/docs/en/channels), a research preview. On Team and Enterprise plans an Owner has to turn channels
  on first (Organization settings → Claude Code → Channels).
- **See every session.** All the Claude Code sessions on this computer, linked or not, with what needs you first. [More below](#lots-of-sessions).
- **Hear from it.** When any session needs an OK, has a question or finishes, it shows up on the glasses and the phone.
- **Start a session.** *"In claude-for-glasses, figure out why the intro clip stutters."* It picks the project you named, then runs
  Claude Code there with your `CLAUDE.md`, settings and tools.
- **Follow your Projects.** Every thread of your [Projects in the Claude app](#projects-in-the-claude-app), also the ones in the cloud.
- **Pick up an older session** and carry on with all its context. Back at your desk, `claude --resume` shows everything.
- **Answer chat.** While this computer is awake, chat questions go to `POST /v1/chat` here. It runs a separate, warm Claude Code that can only answer and search the web, saves nothing, and ignores any `ANTHROPIC_API_KEY` so it stays on your plan. Set `CHAT_MODEL` to change the model (`sonnet`). To keep chat on the API key, change Settings → Chat → Answer with.
- **Plan first.** Before a new task runs, Claude Code reads the project and writes a short plan you say yes to. It can only read, only in
  that project, and never files that hold keys, such as `.env`. It runs on your plan, like chat.
- **Read your email**, if you turn that on. [More below](#your-email).
- **Log your feedback.** *"Claude, I found a bug"* ends up as an issue on this project's GitHub page. [More below](#your-feedback).
- **Start a cloud session.** *"In the cloud, …"* hands the task to `claude --cloud`, so it keeps running after the laptop sleeps.

## Lots of sessions

The board comes from `claude agents --json`, the list behind Claude Code's own agent view. It's read every five seconds while a phone
is connected. Sessions you start with plain `claude` show up too, but only ones linked to the glasses can take a message or an Allow.
Claude Code has no safe way to reach into the others, and resuming one that's still open would start a second copy of it. So the
server refuses, and says why.

To link every new terminal, add this to `~/.zshrc` and open a new window:

```bash
alias claude=claude-glasses
```

`claude agents`, `claude -p`, `claude mcp` and the rest still work as usual, because `claude-glasses` passes them straight through.
Sessions that are already open stay as they are. To link one, quit it and run `claude --continue` in the same folder.

Background sessions (`claude --bg`) take messages too. One that's working gets yours when it finishes. One that's waiting for a yes or
no has to be answered at the computer, in `claude agents`.

## Your email

*"Claude, any new emails from Sam?"* Chat on this computer can search and read your Gmail. It's off until you turn it on:

1. Connect Gmail to your Claude account at [claude.ai/customize/connectors](https://claude.ai/customize/connectors), and sign in to Claude Code
   with that same account. `claude mcp list` then shows **claude.ai Gmail**.
2. Add `CHAT_GMAIL=1` to `~/.claude-code-server.env` and run `./deploy/mac/install.sh` again.

With more than one computer connected, do this on each. A question goes to the one that answered last, and that one can't pass it on.

It only reads. Four of the connector's tools are allowed by name (search, open a thread, open a message, list labels), so it can't send, move or
delete anything.

Emails are written by other people, and one may try to give Claude orders. So questions about your email go to a Claude Code of their own. It has
that one connector and nothing else: no web search, files, commands or other connectors, and it can't pass work on to Claude Code. The one
that answers everything else searches the web, and is never told what an email said. That also means one question can't do both: ask about the
email first, then ask for the rest in your own words. Nothing from your email is saved on this computer.

## Your feedback

When you tell the glasses about a bug or an idea, you read the report there and say yes to it. Then this server logs it as an issue in
[ckaragitz/claude-for-glasses](https://github.com/ckaragitz/claude-for-glasses/issues), with GitHub's own command line tool. The iPhone
holds no key for that, and the server can't be told to write anywhere else.

It takes [`gh`](https://cli.github.com), signed in as you: `brew install gh && gh auth login`. The issue has your account's name on it.
Without `gh`, your iPhone opens GitHub with the report filled in, and you press the button there. A report has a short code in it, and
the server looks for that first, so the same one is never logged twice.

## Projects in the Claude app

A [Project](https://code.claude.com/docs/en/claude-projects) is one Claude you talk to, and the threads it hands work to. The glasses and
the iPhone show it the same way: the project as a star, its threads around it, and what each of them needs. You can talk to the project
or to one thread, answer questions, allow or deny, and start the threads it suggests.

Claude has no way for another app to ask how a Project is doing, so its threads report here by themselves. That takes an address on this
computer that they can reach, and the **glasses-projects** plugin in your Claude account, which makes every thread report to it. It uses
no tokens. Set it up once:

1. Turn on [Funnel](https://tailscale.com/kb/1223/funnel) for this computer if Tailscale asks for it. Then open the address, with the
   glasses app open on your iPhone:

   ```bash
   npm run projects
   ```

2. On [claude.ai/customize/plugins](https://claude.ai/customize/plugins), remove **glasses-projects** if there's one from before. Then
   choose **Add**, then **Upload plugin**, and pick `glasses-projects.zip` in your Downloads folder. It was made for you and holds the key
   to your address, so don't pass it on.
3. Let your threads reach this computer. The network that a Project's threads run in doesn't allow that by itself. In the Claude app, open
   the project's settings, then **Environment**. Under **Cloud environment**, pick or add one. Leave its **Network access** at **Limited**,
   with **Allow package managers** checked, and put your address under **Allowed domains**. Terminal shows it, like
   `your-mac.your-tailnet.ts.net`. One environment does for all your Projects, but each of them has to use it.
4. Start a new thread there, and Terminal says when it has reported. Threads that already run don't change.

If you run `npm run projects` again, it says how it stands and goes on with what's missing.

**What's open.** `npm run projects` opens one address on the internet, on port 443. It takes in reports and gives back your answers, needs
the key that's in your copy of the plugin, and answers 404 to everything else. The rest of this server stays private: your iPhone's own
address moves to port 8443, by itself. `npm run projects off` closes it again.

Claude can read that key in your threads. Someone who gets hold of it can't start, read or approve anything here, and a yes only goes to
the request it was given to. They could put news on your glasses that isn't true. And if they know a thread's ids too, they could pass for
that thread, and get what you tell it from the glasses. `npm run projects new-key` makes a new key and a new plugin, and shuts out the
old one.

**How your iPhone still finds this computer.** While that address is open, this computer's Tailscale name also stands for a server on the
internet, and an iPhone that has seen that goes there, with Tailscale on or off. So the app doesn't use the name to find it. It goes to this
computer's own Tailscale address, port 8786, where [tunnel.ts](src/tunnel.ts) leads it to port 8443 and nowhere else. Only your own devices
can reach that, and the connection is encrypted for this computer's name from end to end. The app learns it by itself or from the code of
`npm run pair`, so both have to be up to date.

**What a thread sends.** Its checklist and messages, what you and the other threads said to it, questions, links to what it made, the name
of its folder, and exactly what a tool would do when it needs your yes. No other code, and no files. Claude Code adds things that aren't
used and aren't kept, like the last message of a turn. The rest is kept in `~/.claude-glasses-boards.json`, which only your user can read,
for two weeks after the last news.

**What things are called.** A thread doesn't say its title when it starts, so it's called after its checklist, and the project after its
repository. The real names come from the project's own chat, once that reports too, or when Claude renames the thread.

**What to expect:**

- Your words reach a thread that's working as soon as it stops for a moment. One that has finished is woken up with
  `claude --cloud`, so this computer has to be awake and signed in to the same account.
- A yes or no from the glasses works for almost ten minutes. After that the thread takes it in the Claude app.
- Some steps insist on an answer in the Claude app, such as deleting an artifact. Threads run in auto mode, where that's what a connector's
  request nearly always is, so the card says to answer it there. In another mode it can't tell, and a yes from the glasses to such a step
  doesn't count.
- When you answer in the Claude app first, the request leaves the glasses once that step is done. Until then, a no from the glasses comes
  too late to stop it.
- While this computer sleeps, a thread waits a few seconds with each report, then goes on without it.
- Nothing from before the setup shows up, and a thread that waits for something the Claude app asks by itself only says that it waits.
- New Projects and their settings are made in the Claude app.

**Threads on this computer.** A thread can also work here, in your own folder. Leave this running there, and choose **Work locally** from
the Project's **+** menu:

```bash
claude-glasses projects
```

It's `claude remote-control` with Claude Code's [hooks](https://code.claude.com/docs/en/hooks) pointed at this server. Its other options
work too, such as `claude-glasses projects --permission-mode default` to be asked more often. In a git project, each thread gets its own
copy of the code. This works without the plugin, and then those threads are on the board with your other sessions. Needs Claude Code
2.1.321 or newer.

## Slides, docs and Cowork

This part doesn't use Claude Code, and works without it installed. When the Mac is asleep or locked, the app has an agent make the
file instead. When you ask for slides or a doc, or say *"in Cowork"*, the
glasses ask first. On *"send"*, the Mac opens a new Cowork session in the Claude app with your notes, using Claude's
[official link](https://support.claude.com/en/articles/14729294-open-claude-desktop-with-a-link), and then presses Return.

The first time, macOS asks to let the helper control the computer (System Settings → Privacy & Security → Accessibility). That
permission is broad, so skip it if you'd rather press Send yourself. It never types when the Mac is locked or another app is in front.

To let Cowork talk back, run this once and reopen the Claude app:

```bash
npm run cowork
```

That adds a small local connector, so Claude can send updates and questions to your glasses, and hear your changes. It works while the
Claude app is open, and relies on Claude choosing to use it. Without it, follow along in the Claude app.

## Memory

What the glasses remember lives on the iPhone. The same connector gives any chat in the Claude app two more tools, and Claude Code gets them as
`glasses-memory`:

- **`recall`** looks things up in a copy of that memory. There's a copy only while **Settings → Memory → Use on my computer** is on, in
  `~/.claude-glasses-memory.json`. Only your user can read that file, and it isn't encrypted beyond your disk's own encryption.
- **`remember`** offers new facts or corrections. They wait here until you keep them on the iPhone, so a web page or a file can't slip something in.

**Keep in step every day** (Settings → Memory) has the Claude app make a scheduled task that compares what Claude remembers with what's on the
iPhone, and adds what's missing on either side. Its instructions hold a code, and `remember` takes that as `sync`. Only facts with the code can be saved without a tap, because
the task reads nothing but the two memories. The chat that made the task has seen the code too, so don't go on in that chat. Turning the switch
off ends the code. The iPhone lists what was saved, with an undo. It still asks when something looks like it could contradict what's there, or
would change what you said yourself. That goes by the words, so do look at the list. What you undo, drop or forget doesn't come back in the same words.

The task runs in Anthropic's cloud and reaches this Mac through the Claude app, so your Mac has to be awake with the Claude app open. For that,
**Require this computer** has to be on in the task's settings in the Claude app. Claude often turns that on itself when it makes the task, but
check it. The time it picks can be some minutes off from 8 AM.

Several facts with the same kind and name are one entry on the iPhone, with a line for each. What `remember` sends is added to that entry. With
`corrects` it replaces it, and a correction that would take away more than what it corrects waits for a yes.

Turning the switch on adds both to Claude Code. You can also do it here:

```bash
npm run memory
```

Claude Code asks before it uses `recall` the first time. Pick "don't ask again" if you want it to look things up by itself.

**What Claude itself remembers about you** can only be read in a chat in the Claude app or on claude.ai. No file or command has it. So *Get it from my
Mac* opens a new chat with the question filled in, presses Return if macOS allows that, and Claude sends the facts with `remember`. That needs the
Claude app to have loaded the connector.

## Run it on your Mac

You need [Node.js](https://nodejs.org) 22 or newer, this repo cloned, and [Tailscale](https://tailscale.com/download) installed and
signed in on both the Mac and the iPhone.

```bash
cd code-server && CODE_ROOTS=~/code ./deploy/mac/install.sh
```

This installs a login item that keeps the server running and generates a pairing
token in `~/.claude-code-server.env`. It listens only on `127.0.0.1`. To reach it
from your phone privately, use [Tailscale](https://tailscale.com):

```bash
tailscale serve --bg 8787
```

If that says "command not found", you have the Mac app: use `/Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg 8787`.

Once your [Projects](#projects-in-the-claude-app) are connected, that address belongs to them. Sharing it again then takes
`tailscale serve --bg --https=8443 8787`, and `npm run pair` tells you when you need it. `npm run projects` also shares port 8786, the
iPhone's own way in.

Then show the pairing code and point your iPhone's camera at it:

```bash
npm run pair
```

The app asks before it connects. Treat the code like a password: anyone who scans it can use Claude Code on this Mac.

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

The pairing token is made for you on first boot. To let it clone private repos, add
`GITHUB_TOKEN=<fine-grained token>` with `sudo -u claude nano /etc/claude-code-server.env`, then:

```bash
sudo systemctl restart claude-code-server && systemctl status claude-code-server
```

For pull requests, sign `gh` in as the same user: `sudo -u claude gh auth login`.

Show the pairing code and point your iPhone's camera at it:

```bash
sudo -u claude bash -c 'cd ~/claude-for-glasses/code-server && npm run pair'
```

## Settings

| Variable | Default | What it does |
| --- | --- | --- |
| `CODE_SERVER_TOKEN` | required | The pairing token the app sends. Use 24+ random bytes. |
| `CODE_ROOTS` | `~/code` | Comma-separated folders whose sub-folders are your projects. |
| `REPOS_DIR` | `~/glasses-repos` | Where `owner/repo` projects get cloned. Their CLAUDE.md, settings and hooks load the same as in any other project. |
| `WORK_DIR` | `~/glasses-work` | Slides, documents and research that aren't about a project each get a folder here. |
| `PROJECT_NAMES` | `~/.claude-glasses-names.json` | What you call your folders, when it isn't their name: `{"~/code/api2": "Shop"}`. Read again each time. |
| `GITHUB_TOKEN` | none | Lets it clone private repos. Sent as a header, never written to `.git/config`, and Claude Code doesn't get it. |
| `CLAUDE_MODEL` | Claude Code's default | Model override. |
| `PLAN_MODEL` | `sonnet` | The model that reads a project and writes the plan before a task runs. |
| `CHAT_GMAIL` | off | `1` lets chat search and read your Gmail. See [Your email](#your-email). |
| `MAX_EFFORT` | `high` | The most that jobs from the glasses may think: `low`, `medium`, `high`, `xhigh` or `max`. Your own Claude Code may be set higher, and still is on this computer. |
| `APPROVAL_TIMEOUT_S` | `1800` | Seconds to wait for Allow / Deny before it's skipped. Half an hour, since they may have put the glasses down. Claude is told you didn't answer, not that you said no. |
| `HOST`, `PORT` | `127.0.0.1`, `8787` | Where it listens. Keep it on localhost and expose it with Tailscale. |
| `CODE_SERVER_MOCK` | off | `1` runs a scripted Claude Code for demos and tests. |

## API

All calls need `Authorization: Bearer <CODE_SERVER_TOKEN>`.

| Call | Does |
| --- | --- |
| `GET /v1/health` | Liveness check (no token needed) |
| `GET /v1/projects` | Project names it can work in |
| `GET /v1/sessions` | Every session: open, in the background and recent. `state` is `needs`, `working`, `done` or `earlier`, and `note` says what about. |
| `POST /v1/sessions` `{prompt, project?, said?, auto?, where?}` | Start a session. Without a `project` it goes to the one that's named in `said`, or in the prompt. `where` is `cowork` for the Claude app, `cloud` for a cloud session, or `desk` (with a `title`) for work that isn't about a project. |
| `GET /v1/sessions/:id/files/:name` | A file that a `desk` session made |
| `POST /v1/chat`, `POST /v1/chat/warm` | One answer (SSE), and getting ready for one while you're still talking. When the phone hangs up, or asks something else in the same conversation, that answer stops and the same Claude Code takes the next question |
| `POST /v1/chat/counts` `{early}` | A question that was sent before you were surely done talking counts now. It was sent with the same `early`, and until then Claude Code there holds its web searches |
| `POST /v1/plan` `{system, question, schema, project}` | A plan for a task (SSE), made by looking at that project. Claude Code only gets tools that read, only inside that folder, and not files that hold keys. |
| `POST /v1/feedback` `{id, kind, title, body}` | Log a bug or an idea on GitHub. 409 when only you can fix what's in the way, such as signing in to `gh`. |
| `POST /v1/sessions/:id/messages` `{text, auto?}` | Follow up, or pick up an earlier session. 409 if it's open somewhere it can't be reached. |
| `GET /v1/sessions/:id/stream?after=<seq>` | Live events (SSE), resumable by sequence number |
| `POST /v1/sessions/:id/decisions` `{approvalId, allow}` | Answer an Allow / Deny |
| `POST /v1/sessions/:id/answers` `{questionId, answer}` | Answer a question |
| `GET /v1/events` | Everything that needs you, across all sessions (SSE) |
| `GET /v1/memory`, `PUT /v1/memory` `{about, facts, saves?}`, `DELETE /v1/memory` | What Claude here wants to add, the copy `recall` reads, and deleting that copy |
| `POST /v1/memory/settled` `{ids?}` | Those were kept or dropped on the phone |
| `POST /v1/memory/ask` `{daily?}` | Have the Claude app send what it remembers, or make the task that does it every day |
| `GET /v1/boards`, `GET /v1/boards/:id` | Your Projects with their threads, and whether the cloud can report here |
| `POST /v1/boards/:id/messages` `{to, text}` | Say something to a Project (`lead`) or one of its threads. `when` is `later` when it's in the middle of something. |
| `POST /v1/boards/:id/decisions` `{to, ask, allow}` | Answer a thread's Allow / Deny. 409 when it asks for something else by now. |
| `PUT /v1/boards/:id` `{name}`, `DELETE /v1/boards/:id` | Call it something else on the glasses, or take it off until there's news |
| `POST /v1/sessions/:id/interrupt` | Stop the current turn |
| `DELETE /v1/sessions/:id` | Stop it and drop it from the glasses. The transcript stays. |

## Develop

```bash
npm install && npm test
```

```bash
CODE_SERVER_MOCK=1 npm run dev
```

Tested against the real Claude Code: messages into an open terminal, approvals relayed from it, its "finished" alerts, and the Agent
SDK path with approvals and questions, and the list of open sessions. Not tested against the real thing: `claude --cloud`, messages to
background sessions, Cowork in the Claude app, and the memory tools in the Claude app.
