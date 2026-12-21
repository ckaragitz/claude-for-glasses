# Claude on your glasses

**A guide to what you're getting, how it keeps your stuff private, and how it works.**

<p align="center">
  <img src="../ios/ClaudeGlasses/Resources/Assets.xcassets/clawd.imageset/clawd@3x.png" width="96" alt="Clawd">
</p>

Your Meta Ray-Ban Display glasses have a screen in the lens, a camera, microphones
and speakers. This app puts **Claude**, Anthropic's AI, on that screen. You talk,
and Claude's answer appears in the corner of your eye. You can show it what you're
looking at. You can also hand it real jobs and let it work on them while you go
about your day.

All of it runs on **your own Anthropic account**. Meta's AI isn't involved.

---

## What you can do

### 1. Just ask

Say **"Hey Meta, open Claude"** (or pinch **Ask**), then talk normally.

<p align="center">
  <img src="simulation/native/02-listening.glass.png" width="32%">
  <img src="simulation/native/03-thinking.glass.png" width="32%">
  <img src="simulation/native/05-answer.glass.png" width="32%">
</p>

You don't stare at a spinner. You can watch Claude work:

- **Listening.** The words appear as you say them.
- **Thinking.** A live, one-line summary of what Claude is working out.
- **Searching.** When it needs current facts (scores, weather, news, prices), it
  searches the web. It shows which sites it used.
- **Answering.** The answer streams in. The key fact is shown big, so you get it
  at a glance. Long answers are split into pages you flick through.

Ask follow-ups. It remembers the conversation until you've been quiet for 15
minutes.

### 2. Look: "what am I looking at?"

Press **Look** (or the capture button on the glasses). The glasses take **one**
photo, and then you ask about it.

<p align="center">
  <img src="simulation/native/09-look-listen.glass.png" width="45%">
  <img src="simulation/native/10-look-answer.glass.png" width="45%">
</p>

Some things to try:
- "What plant is this, and how often do I water it?"
- "What does this sign say in English?"
- "Is this a good price for this wine?"
- "What's wrong with this error message?"
- "How do I reset this thermostat?"

Look is **off until you switch it on** in Settings. Even then, the camera only
turns on when you press the button. It takes one shot, then turns off.

### 3. Agents: give Claude a job

This is the big one. An **agent** is Claude with its own computer in Anthropic's
cloud. It can browse, read, write files and run code, step by step, for minutes at
a time. You say the task, then go do something else.

<p align="center">
  <img src="simulation/native/12-agent-working.glass.png" width="32%">
  <img src="simulation/native/13-approval.glass.png" width="32%">
  <img src="simulation/native/14-agent-done.glass.png" width="32%">
</p>

- "Research the three best carry-on suitcases under $300 and compare them."
- "Plan a 4-day trip to Napa with a good mix of wineries and food."
- "Read my project and fix the failing tests."
- "Summarize the last month of news about the Fed."

You can watch each step tick by on the glasses. If the agent wants to do something
that matters (run a command, open a web page), a card asks **Allow** or **Deny**.
Or turn on **auto mode** and let it run. When it's done, Clawd does a little victory
hop and you get the report. You can run several agents at once.

### 4. The iPhone side

The phone app is the control room:

- a live mirror of what's on your glasses
- a keyboard for when you'd rather type, or to ask about a photo from your camera
  roll
- cards for each agent, with its steps, approvals and final report
- Settings, including a plain-English list of exactly what leaves the phone

It's built to feel alive. Clawd the crab has moods: idle, busy, asking, happy and
sleepy. The Claude starburst spins while it thinks. A glow around the glasses
mirror changes color with what Claude is doing. Finished agents get a burst of
confetti, and the phone gives a little tap when an answer lands.

---

## How this is different from Mira

Mira is a good product built around a different idea. As it's described publicly,
it's an **audio-first** pair of AI glasses. It focuses on listening to
conversations, keeping text memories of them and summarizing them, and it
deliberately has **no camera**. It also has a small display for glanceable info,
translation and a voice assistant.

This setup is built for **doing things**, not only remembering them.

| | Mira | Claude on your Ray-Ban Displays |
| --- | --- | --- |
| **Sees what you see** | No camera, by design | **Look**: one photo on demand, then ask about it |
| **The AI** | Mira's assistant | **Claude**, Anthropic's top model, on your own key |
| **Shows its work** | Answers | Live thinking, then web searches with sources, then the answer |
| **Does tasks for you** | Not its focus | **Agents** that research, write and code in their own cloud computer, with Allow/Deny |
| **Code and detail** | Short text | Code cards, paged long answers, the key fact in big type |
| **Your data** | Mira's service and policies | **Your** Anthropic account, nothing in between (see below) |

The short version: Mira is a memory aid. This is Claude, the same AI people pay for
on their computers, but in your eyeline, able to see, search and get real work
done.

They don't compete for the same moment, either. Keep Mira for remembering
conversations, and grab the Ray-Bans when you want to *see*, *ask* or *get
something done*.

---

## Privacy: what's promised, and what isn't

You were clear that you don't want Meta seeing your stuff, and you want Claude
rather than Meta's AI. The app is built around that.

### What the app guarantees

**🔒 Your conversations go to one place: Anthropic.**
Your questions, Claude's answers and any Look photos go straight from your iPhone
to Anthropic, on an encrypted connection. They aren't sent through a company
server, through us or to Meta. There is no "Claude for Glasses" server at all.

**🔑 Your key stays on your phone.**
Your Anthropic API key is saved in the iPhone's Keychain, the same vault iOS uses
for passwords. It's locked to **this phone only**, so it doesn't sync to iCloud or
get backed up anywhere else.

**📷 The camera is off unless you ask.**
Look is switched off out of the box. When it's on, the camera opens only when you
press the button. It takes one photo and closes again. There's no video, no
background capture and nothing on a timer. The photo goes only to Claude.

**🚫 Meta's toolkit analytics are switched off.**
The app connects to the glasses with Meta's developer toolkit. That toolkit can
send Meta usage analytics, and the app opts out of them.

**🧹 Nothing piles up.**
Chat history lives only in the app's memory. It's wiped after 15 quiet minutes, or
whenever you tap "Start a fresh conversation". It's never saved to the phone.
Agent sessions are deleted from your Anthropic account when you dismiss them.

**🎓 Anthropic doesn't train on it.**
Under Anthropic's commercial API terms, what you send through your API key isn't
used to train their models by default.

**👀 You can check all of this.**
Settings has a **"What leaves this phone"** section that lists everything in plain
English. The code is all in this repository for anyone to read.

### What it can't promise (being straight with you)

- **The glasses are still Meta hardware.** They run Meta's software, and you pair
  them with Meta's app (the Meta AI app). This app controls what *it* does. It
  can't control what Meta's own software does on its own. Spend five minutes in
  the Meta AI app's privacy settings: turn off whatever you don't want, such as
  cloud media and voice recordings.
- **Your voice is turned into text by Meta's speech feature.** The app only
  receives the text. Where that conversion happens is up to Meta's software, not
  this app.
- **Saying "Hey Meta" is Meta's wake word.** Saying "Hey Meta, open Claude" just
  launches Claude. From that point on, your questions go to Claude, not Meta AI.
- **Web searches** (when Claude looks something up) go through Anthropic's search
  tool. Agents can't browse unless you allow it in Settings.

**Bottom line:** everything you ask Claude, and everything you show it, stays
between your phone and your Anthropic account.

---

## How it works

```mermaid
flowchart LR
  G["🕶️ Glasses<br/>screen · mic · camera · buttons"]
  P["📱 iPhone app<br/>(your key in the Keychain)"]
  A["Anthropic<br/>Claude + agents"]
  G -- "your words (as text),<br/>button presses,<br/>a Look photo" --> P
  P -- "what to show on the screen" --> G
  P -- "encrypted, with your key" --> A
  A -- "thinking, answers,<br/>agent steps" --> P
```

1. **The glasses are the screen and the senses.** They show what the app tells them
   to show, and they pass back your words, your taps and the occasional photo. The
   connection is Bluetooth to your iPhone, using Meta's official developer toolkit
   for these glasses.
2. **The iPhone app is the brain stem.** It holds your key, talks to Claude, and
   decides what goes on the little screen. That means short pages, big key facts
   and code in cards.
3. **Anthropic runs Claude.** For questions, the app uses Claude with live
   "thinking" summaries and web search, streamed word by word. For agents, it uses
   Anthropic's **Managed Agents**: Claude gets its own sandboxed computer in the
   cloud, works through the task and reports each step back, so you can watch it
   on your glasses.

### Controls cheat sheet

| Do this | To |
| --- | --- |
| "Hey Meta, open Claude" | Open Claude and start listening |
| Pinch **Ask** | Ask something |
| Press **Look**, or the capture button | Take one photo and ask about it |
| Swipe or D-pad | Move between buttons, or turn pages of a long answer |
| Pinch **Allow** / **Deny** | Answer an agent's question |
| Back | Go back, or cancel listening |

---

## What's left before it's on your face

The app is written, and you can try it in demo mode. These steps remain:

1. **Build it on a Mac** with Xcode and put it on your iPhone.
2. **Register it with Meta's developer program.** That's free, and it's how the
   glasses agree to talk to the app.
3. **Add your Anthropic API key** in the app's Settings. Make one at
   console.anthropic.com. Until then, it runs in demo mode with sample answers.
4. **Pair the glasses** from the app, and you're off.

Enjoy it. 🦀✨
