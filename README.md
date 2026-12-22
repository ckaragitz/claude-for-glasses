<p align="center">
  <img src="docs/media/intro.gif" width="360" alt="Claude intro animation, as it plays on the glasses">
</p>

<h1 align="center">Claude for Glasses</h1>

<p align="center">
  <b>Claude in the corner of your eye.</b><br>
  Ask anything. Show it what you see. Send it off to get real work done.<br>
  On Meta Ray-Ban Display, running on <i>your</i> Anthropic account.
</p>

<p align="center">
  <img alt="iPhone" src="https://img.shields.io/badge/iPhone-native_app-D97757?style=flat-square">
  <img alt="Glasses" src="https://img.shields.io/badge/Meta_Ray--Ban-Display-D97757?style=flat-square">
  <img alt="Privacy" src="https://img.shields.io/badge/your_key-no_middleman-2A1C16?style=flat-square">
  <img alt="Camera" src="https://img.shields.io/badge/camera-off_until_you_ask-2A1C16?style=flat-square">
</p>

---

## 💬 Just ask

Say **"Hey Meta, open Claude"**, or pinch **Ask**, and talk like you would to a
person. You don't watch a spinner: you see Claude **think**, **search the web**
(with sources) and **write the answer** as it streams in.

<table>
<tr>
<td width="50%"><img src="docs/media/ask.gif" alt="Asking Claude: listening, thinking, searching, answering"></td>
<td>

- **Listening.** Your words appear as you say them.
- **Thinking.** A live one-line summary of what Claude's working out.
- **Searching.** When it needs today's facts (scores, weather, prices, news).
- **Answering.** The key fact in big type, so you get it at a glance. Long
  answers are split into pages, and code shows up in a card.

Follow-ups just work. It remembers the conversation until you've been quiet for
15 minutes.

</td>
</tr>
</table>

## 👁️ Look: "what am I looking at?"

<table>
<tr>
<td>

Press **Look** (or the capture button). The glasses take **one** photo, then you
ask about it:

- *"What plant is this, and how often do I water it?"*
- *"What does this sign say in English?"*
- *"Is this a good price for this wine?"*
- *"How do I reset this thermostat?"*

Look is **off until you turn it on**. Even then, the camera opens only when you
press the button. It takes one shot and closes again.

</td>
<td width="50%"><img src="docs/media/look.gif" alt="Look: take a photo, ask about it"></td>
</tr>
</table>

## 🤖 Agents: hand Claude a job

<table>
<tr>
<td width="50%"><img src="docs/media/agents.gif" alt="An agent working, asking for approval and finishing"></td>
<td>

An **agent** is Claude with its own computer in Anthropic's cloud. It browses,
reads, writes files and runs code, step by step, for as long as the job takes.
Say the task, then go live your life.

- *"Compare the three best carry-on suitcases under $300."*
- *"Plan four days in Napa: wineries, food, no rushing."*
- *"Read my project and fix the failing tests."*

Watch each step tick by. When it wants to do something that matters, you get an
**Allow / Deny** card, or you can turn on **auto mode** and let it run. Run
several agents at once.

</td>
</tr>
</table>

<p align="center">
  <img src="docs/media/done.gif" width="300" alt="Agent finished: Clawd celebrates"><br>
  <sub>When an agent finishes, Clawd does a victory hop right on your glasses.</sub>
</p>

## 👩‍💻 Code mode: your developer, on your face (optional)

<table>
<tr>
<td>

Turn it on once in **Settings → Code mode** and a **Code** button appears on the
glasses. Say what to build or fix, and Claude branches, edits, runs the tests and
opens a pull request. You watch each step and approve anything risky (or use auto
mode).

Pick the setup that fits:

- ✨ **Claude coding agent** (easiest). A developer agent in Anthropic's cloud
  works in the GitHub repos you choose. All it needs is your Claude key and a GitHub
  token that only covers those repos.
- 💻 **Your own Claude Code, on your Mac.** Step away from your desk mid-session?
  Your recent Claude Code sessions show up on the glasses. Tap one and say
  *"actually, look into why the upload is slow"*. It picks up right where you
  left off, on your Claude plan.
- ☁️ **Your own Claude Code, in the cloud.** Same thing on an always-on Google
  Cloud VM, so you can start new sessions even when the laptop is closed.

</td>
<td width="50%"><img src="docs/media/code.gif" alt="Code mode: pick up a desk session, approve the tests, PR opened"></td>
</tr>
</table>

## 📱 The iPhone is the control room

- A live mirror of your glasses, with a glow that changes color as Claude
  listens, thinks, searches and writes.
- Clawd the crab has moods (idle, busy, asking, happy, sleepy), and the starburst
  spins while Claude thinks.
- Type instead of talking, or ask about a photo from your camera roll.
- Agent cards show live steps, approvals and the final report. Confetti when they
  land.
- Haptic taps when the answer starts, when it's done and when an agent needs you.
- A plain-English **"What leaves this phone"** page in Settings.

---

## ⚡ How it works

<p align="center">
  <img src="docs/media/how-it-works.svg" width="100%" alt="Glasses connect to the iPhone over Bluetooth; the iPhone talks to Claude directly with your key">
</p>

1. **The glasses are the screen and the senses.** They show what the app sends
   them, and pass back your words, taps and the occasional photo. They connect
   over Bluetooth with Meta's official developer toolkit.
2. **The iPhone app is the brain stem.** It holds your key, talks to Claude, and
   lays out answers for a tiny screen: short pages, big key facts, code cards.
3. **Anthropic runs Claude.** For questions, you get Claude with live thinking
   summaries and web search, streamed word by word. For agents, Anthropic's
   **Managed Agents** give Claude a sandboxed cloud computer and report every
   step back to your glasses.

| Do this | To |
| --- | --- |
| "Hey Meta, open Claude" | Open Claude and start listening |
| Pinch **Ask** | Ask something |
| **Look**, or the capture button | Take one photo and ask about it |
| Swipe or D-pad | Move between buttons, or turn the pages of a long answer |
| Pinch **Allow** / **Deny** | Answer an agent |
| Back | Go back, or cancel listening |

---

## 🆚 A big step up from Mira

Mira is a good product built around a different idea. As it's publicly described,
it's **audio-first** AI glasses: it listens to conversations, keeps text memories
and summaries of them, and deliberately has **no camera**. It also has a small
display, translation and a voice assistant.

This setup is built for **seeing and doing**, not only remembering.

| | Mira | Claude for Glasses |
| --- | --- | --- |
| **Sees what you see** | No camera, by design | **Look**: one photo on demand, then ask |
| **The AI** | Mira's assistant | **Claude**, Anthropic's top model, on your own key |
| **Shows its work** | Answers | Live thinking, then web searches with sources, then the answer |
| **Does jobs for you** | Not its focus | **Agents** that research, write and code in their own cloud computer |
| **Writes software** | No | **Code mode**: ships pull requests, or steers your own Claude Code from across the house |
| **Detail on screen** | Glanceable info | Paged answers, the key fact in big type, code cards |
| **Your data** | Mira's service and policies | **Your** Anthropic account, with nothing in between |

Mira is a memory aid. This is Claude, the same AI people pay for on their
computers, in your eyeline, able to see, search and get real work done. Keep Mira
for remembering conversations, and grab the Ray-Bans when you want to *see*,
*ask* or *get something done*.

---

## 🔒 Privacy, in plain English

Built for someone who would rather Meta didn't see what he's asking about, and who
wants Claude rather than Meta's AI.

| | The promise |
| --- | --- |
| 🔒 **One destination** | Questions, answers and Look photos go from your iPhone straight to Anthropic, encrypted. There's no company server in between, and nothing goes to us or to Meta. |
| 🔑 **Your key stays put** | It's saved in the iPhone Keychain and locked to **this phone**. It never syncs to iCloud. |
| 📷 **Camera off unless you ask** | Look is off out of the box. When it's on, it takes one photo when you press the button, then closes. No video, nothing in the background. |
| 🚫 **Toolkit analytics off** | The app opts out of the Meta developer toolkit's analytics and crash reports. |
| 🧹 **Nothing piles up** | Chat lives only in memory and is wiped after 15 quiet minutes. Dismissed agent sessions are deleted from your account. |
| 🎓 **Not used for training** | Under Anthropic's commercial API terms, your API traffic isn't used to train models by default. |
| 🧑‍💻 **Code mode stays scoped** | Off unless you set it up. The GitHub token sits in the Keychain and is handed only to Anthropic's vault and git proxy, never to the agent's sandbox. With your own Claude Code, your Claude sign-in never leaves that machine, and the phone reaches it over your private Tailscale network with a pairing token. |
| 👀 **Checkable** | Settings lists exactly what leaves the phone, and every line of code is in this repo. |

**What it can't promise.** The glasses are still Meta hardware, running Meta
software, and they pair through the Meta AI app. This app controls what *it* does,
not what Meta's own software does. Meta's speech feature turns your voice into
text: the app receives only the text, but where that conversion happens is up to
Meta's software. "Hey Meta" is Meta's wake word. Saying "Hey Meta, open Claude"
hands over to Claude, and from then on your questions go to Claude. Take five
minutes in the Meta AI app's privacy settings and turn off what you don't want.

---

<details>
<summary><b>🖼️ Every glasses screen</b>, rendered through the lens</summary>

![The app's glasses screens, simulated through the lens](docs/simulation/native/sheet.png)

*The native app's real glasses screens, rendered at the display's 600×600 and
composited the way an additive display looks through the lens (black is
see-through).*

</details>

---

# 🛠️ For builders

**Status:** the app is written and runs in demo mode. It hasn't been built in
Xcode yet. To get it onto the glasses: build it on a Mac, register it with Meta's
developer program, add an Anthropic API key in Settings, and pair the glasses.

### Two ways to run it

| | **iPhone app** (recommended) | **Web app + relay** |
| --- | --- | --- |
| Folder | `ios/` | `glasses-app/` + `relay/` |
| Where Claude is called from | The iPhone, directly | Your relay server |
| API key lives | In the iPhone Keychain | On the relay |
| Voice | Meta toolkit speech | Glasses dictation |
| Look (camera + Claude vision) | Yes, opt-in | No |
| Agents with approvals | Yes | Yes |
| Server to host | None | The relay |

```
iPhone app:   glasses ──Bluetooth──▶ iPhone ──HTTPS──▶ api.anthropic.com
Web app:      glasses ──HTTPS──▶ relay ──▶ api.anthropic.com
```

### iPhone app

See [`ios/README.md`](ios/README.md). In short, the setup is
`brew install xcodegen && cd ios/ClaudeGlasses && xcodegen`, then open it in
Xcode, set your team and Meta app ID, and run it on the iPhone. It starts in
demo mode. Add the API key in Settings.

### Code mode (optional)

Set it up in the app under **Settings → Code mode**:

- **Claude coding agent** needs nothing to host. Add a fine-grained GitHub token
  (Contents and Pull requests: read and write, on just the repos you pick) and the
  repos. The app creates a Managed Agent with GitHub's MCP server. Each task mounts
  the repo through Anthropic's git proxy, so the token never enters the sandbox.
- **My Claude Code** talks to [`code-server/`](code-server/README.md), a small
  server that runs your own Claude Code through the Claude Agent SDK. Install it
  on your Mac (`code-server/deploy/mac/install.sh`, which can pick up your
  keyboard sessions) or on a Google Cloud VM (`code-server/deploy/gcp/`), reach
  it over Tailscale, and paste its address and pairing token into the app.

### Web app + relay

#### Try it now, in demo mode (no API key)

```bash
cd relay && npm install && CLAUDE_GLASSES_MOCK=1 npm run dev
```

```bash
cd glasses-app && npm install && npm run dev
```

Open the Vite URL at 600×600. Arrow keys work as the D-pad and Enter works as
a pinch. To render every screen, run `cd glasses-app && npm run build && npm run simulate`.

#### Go live

1. Give the relay a key: `ant auth login` on the machine that runs it, or set
   `ANTHROPIC_API_KEY`. See `relay/.env.example` for every setting
   (`AGENT_AUTO_APPROVE=1` turns on auto mode).
2. Create the agent once with `cd relay && npm run setup-agent`. Copy the
   printed `CLAUDE_ENVIRONMENT_ID` and `CLAUDE_AGENT_ID` into the relay's
   environment.
3. Set `RELAY_TOKEN` to a long random string. Build the app, then serve it
   from the relay over HTTPS: `STATIC_DIR=../glasses-app/dist npm start`
   behind any HTTPS host.
4. On the phone, open the Meta AI app and go to Devices → Display glasses
   settings → App connections → Web apps → Add a web app. Enter the name
   `Claude` and the URL `https://<your-relay>/?token=<RELAY_TOKEN>`. The app
   saves the token on the glasses and removes it from the URL.

### Tests and simulations

```bash
cd relay && npm test                      # relay: mock flows + live mapping vs a fake Claude API
cd ios/ClaudeKit && swift test            # iPhone engine: chat, vision, agents, approvals, auto mode, Code mode
cd code-server && npm test                # Claude Code server: auth, approvals, picking up keyboard sessions
ios/GlassesSim/simulate.sh                # render the native glasses screens to docs/simulation/native
docs/media/make-media.sh                  # rebuild the README GIFs from the clips and renders
```

Brand assets and their sources are listed in
`glasses-app/src/assets/brand/README.md`.
