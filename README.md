<p align="center">
  <img src="docs/media/intro.gif" width="360" alt="Claude intro animation">
</p>

<h1 align="center">Claude for Glasses</h1>

<p align="center">
  <b>Claude in the corner of your eye.</b><br>
  Ask anything. Show it what you see. Send it off to get real work done.<br>
  On Meta Ray-Ban Display, running on <i>your</i> Claude plan or your own API key.
</p>

<p align="center">
  <img alt="iPhone" src="https://img.shields.io/badge/iPhone-native_app-D97757?style=flat-square">
  <img alt="Glasses" src="https://img.shields.io/badge/Meta_Ray--Ban-Display-D97757?style=flat-square">
  <img alt="Privacy" src="https://img.shields.io/badge/your_plan_or_key-no_middleman-2A1C16?style=flat-square">
  <img alt="Camera" src="https://img.shields.io/badge/camera-off_until_you_ask-2A1C16?style=flat-square">
</p>

---

## 🗣️ "Claude, …"

That's the whole interface. While the glasses are connected to the app, say
**"Claude"** and then whatever you want. No menus.

| Say | And |
| --- | --- |
| *"Claude, what's the weather this afternoon?"* | You get the answer in your view |
| *"Claude, take notes, I'm meeting the Acme team"* | **Assistant** starts following along |
| *"Claude, let's make a presentation from this"* | A deck starts taking shape, and you keep talking to change it |
| *"Claude, ask Research to compare the top three"* | Your own agent gets the job |
| *"Claude, look into this auth middleware"* | You agree on [a plan](#-it-plans-before-it-works), and it lands in the terminal you left open |
| *"Claude, tell Photo Book to add page numbers"* | Your [Claude Project](#-your-projects-live) hands it to a thread |
| *"Claude, switch to the cloud box"* | Code goes there from now on |
| *"Claude, remind me at five to call Sam"* | It taps you at five, even with the app closed |
| *"Claude, how are my jobs doing?"* | One list of what's running, what's done and what's new |
| *"Claude, any new emails from Sam?"* | It looks in your Gmail, if you've [turned that on](code-server/README.md#your-email) |
| *"Claude, what did I miss?"* | [One list](#-it-finds-you) of what needs you and what's new |
| *"Claude, save that"* | The answer goes in your notes, on your iPhone |
| *"Claude, read it to me"* | You hear the whole answer, once Claude has [its own voice](#-it-talks-if-you-like) |
| *"Claude, I found a bug"* | What you were doing waits while you [tell it what's wrong](#-found-a-bug-tell-it) |
| *"Claude, go quiet"* | The view clears and the microphone goes off |
| *"Claude, what can I say?"* | Ideas, right in your view |

Prefer a button? Press the **action button** and talk, or pinch **Talk**. You can turn
hands-free off in Settings.

Each mode has its own look, so you always know where you are:

<p align="center">
  <img src="ios/ClaudeGlasses/Resources/Assets.xcassets/starburst.imageset/starburst@3x.png" width="72" alt="Chat: the Claude starburst">&nbsp;&nbsp;&nbsp;&nbsp;
  <img src="ios/ClaudeGlasses/Resources/Marks/mark-assistant-0@2x.png" width="72" alt="Assistant: the starburst inside turning rings">&nbsp;&nbsp;&nbsp;&nbsp;
  <img src="ios/ClaudeGlasses/Resources/Assets.xcassets/clawd.imageset/clawd@3x.png" width="72" alt="Agents: Clawd">&nbsp;&nbsp;&nbsp;&nbsp;
  <img src="ios/ClaudeGlasses/Resources/Marks/mark-code-0@2x.png" width="72" alt="Code: the starburst inside a terminal window"><br>
  <sub><b>Chat</b> &nbsp;·&nbsp; <b>Assistant</b> &nbsp;·&nbsp; <b>Agents</b> &nbsp;·&nbsp; <b>Code</b></sub>
</p>

## ☀️ It runs your day

<table>
<tr>
<td width="50%"><img src="docs/media/everyday.gif" alt="A brief of the day, what you promised Priya, a reminder set by voice, and the reminder going off"></td>
<td>

- *"Claude, brief me"* pulls together your calendar, what you know about the people in
  it, and what's still open. *"Prep me for my next meeting"* does it for one.
- *"Claude, what did I promise Priya?"* It remembers who owes what, and by when.
- *"Claude, remember that Priya likes oat milk."* *"Forget that."* *"Undo that."*
- *"Claude, add the security review to my list."* *"Mark the security review as done."*
- *"Claude, set a timer for ten minutes."* It rings your iPhone and shows in your view.
- *"Claude, bigger text."* *"Claude, show me that again."*

Tell it your name, your city and what you do once, in **Settings → About you**, and
answers fit you. The calendar is off until you turn it on, and the app only reads it.

</td>
</tr>
</table>

## 🔊 It talks, if you like

Add an [ElevenLabs](https://elevenlabs.io) key in **Settings → Claude's voice** and Claude
answers out loud, in a British voice you pick. You need one of their paid plans.

- Ask out loud and you hear the whole answer. Or have it say one short line, with the rest in your view.
- It tells you when a job is done or needs you, and about reminders and heads-ups.
- *"Claude, stop"* or the action button ends it. *"Claude, voice off"* turns it off.
- It never reads code or commands out loud, and never uses the iPhone's own speaker.

## ✨ It's a step ahead

<table>
<tr>
<td>

The best help is the kind you didn't have to ask for:

- **Good morning.** Put the glasses on and see what's first and what's due today.
- **Before you meet someone.** Ten minutes ahead: *"You owe Priya the pricing sheet, due today."*
  If there's nothing worth saying, it says nothing.
- **When you make a promise.** Say *"I'll send it Friday"* in a meeting, and as you wrap up it offers to
  remind you. *"Yes"* is enough.
- **When the phone rings.** Assistant stops listening, and starts again after you hang up.
- **When the signal drops.** Your question waits, and gets answered when you're back online.

Your iPhone works out the good mornings and heads-ups itself, so they cost nothing. One switch in Settings turns them off.

</td>
<td width="50%"><img src="docs/media/ahead.gif" alt="Good morning, a heads-up before a meeting, an offer to set a reminder, pausing for a call, and going quiet"></td>
</tr>
</table>

## 💬 Chat

You don't watch a spinner. You see Claude **think**, **search the web** (with
sources) and **write the answer** as it streams in.

<table>
<tr>
<td width="50%"><img src="docs/media/ask.gif" alt="Asking Claude: listening, thinking, searching, answering"></td>
<td>

- **Listening.** Your words appear as you say them.
- **Thinking.** A live one-line summary of what Claude's working out.
- **Searching.** When it needs today's facts (scores, weather, prices, news).
- **Answering.** The key fact in big type, so you get it at a glance. Long
  answers are split into pages. Code looks like code: monospaced, in color, broken where it
  makes sense, and edits show as a red and green diff.

Follow-ups just work. It remembers the conversation until you've been quiet for
15 minutes. If something fails, **Try again** is one tap.

</td>
</tr>
</table>

## 🧠 Assistant: think out loud, together

<table>
<tr>
<td>

Turn it on and ramble, or bring it to a meeting. Claude follows along and keeps a
**live board**: what's being discussed, what got decided, who's doing what. When staying
quiet would cost you, it gives you **something to say**: *"Who signs off on pricing? Nobody has it yet."*

- *"Claude, capture this"* adds a photo of the whiteboard.
- *"Claude, what should I ask?"* gets you a nudge right away.
- *"Claude, wrap up and make slides"* turns it into a deck.

It never runs on unnoticed: after an hour, or a quiet quarter of an hour, it stops
listening and asks if you're still going. The board is saved as it goes, so a dead battery
doesn't cost you your notes.

Notes stay on your iPhone. People, projects and decisions go into a
**memory map** you can explore and edit, so next time it already knows who Priya is.

**It can start with what Claude already knows about you.** In **Settings → Memory**, tap *Get it from my Mac*, or ask
Claude on your iPhone and paste its answer. You see everything first, and one tap keeps it. Turn on *Use on my
computer*, and the Claude app and Claude Code there know it too. What they learn waits on your phone for a tap. Or turn on
*Keep in step every day*: a task in the Claude app then compares the two memories every morning and adds what's missing on either side. Your
phone shows what was added, with an undo.

**Slides and docs happen in Cowork.** *"Turn these ideas into a slide deck."* You agree on
[a plan](#-it-plans-before-it-works) first. Say *"send"* and a new Cowork session starts in the Claude app on your Mac, with your
notes. Its progress and questions come to your glasses, and you just say what to change.

**Mac asleep or locked?** A Claude agent makes a real PowerPoint, Word or PDF file instead. It
lands on your iPhone, ready to open or share, and in your Google Drive if you connect it.
Ask for a flyer, poster or one-pager the same way.

</td>
<td width="50%"><img src="docs/media/assistant.gif" alt="Assistant: a live board, a suggestion of what to say, notes, then a deck"></td>
</tr>
</table>

> The glasses' speech feature gives text without saying who's talking, so Claude works out
> names only from what's said ("thanks, Priya"), and leaves them out when it can't tell.
> Let people know before you use it in a meeting: recording rules vary by place.

### What an agent can make

<img src="docs/media/studio.png" alt="Six slides, a two-page Word document and a flyer, all built with the design kit">

<sub>Samples built with the app's design kit, using made-up content. The app hasn't made one through a live agent yet.</sub>

The app gives its agent a **design kit** it wrote and tested, so it isn't starting from a blank page:

- **It plans, the kit draws.** Claude decides the story and picks from 13 kinds of slide. The
  kit handles type, color and spacing. Charts, tables and titles stay editable in PowerPoint.
- **It looks at its work.** Every page is turned into a picture and checked. The kit speaks up
  about text that doesn't fit, missing notes or colors that are hard to read.
- **A second Claude reviews it** against a checklist, and sends it back up to three times. You
  see *Checking the work* and *Making it better* on the glasses.
- **Nothing made up.** If a number is missing, it tells you instead of inventing one.

**One brand kit, or ten.** Save a kit for each look you use in **Settings → My Claude → Brand kits**: your company, a
client, your golf league. A kit is a name and two colors, plus a logo and, best of all, their own PowerPoint template.
Salesforce's colors are ready in one tap, and any other kit takes a minute. Then just say the name: *"make a deck for
Acme"*. *"Make a work deck"* uses the kit you marked as work, and *"no brand"* uses none. If Claude can't tell, it asks on
the glasses. Each kit's files stay with that kit's jobs, so one client's logo never ends up in another's deck.

The review makes a better file but takes longer and uses more of your API credit than a single
draft. The kit is in [`Studio/`](ios/ClaudeKit/Sources/ClaudeKit/Studio), and the app adds it to
your own Anthropic account the first time an agent runs.

## 👁️ Look: "what am I looking at?"

<table>
<tr>
<td>

Press **Look** (or the capture button). The glasses take **one** photo, then you
ask about it:

- *"What's this tall grass on the dune, and can I pick some?"*
- *"What does this sign say in English?"*
- *"Is this a good price for this wine?"*
- *"How do I reset this thermostat?"*

Look is **off until you turn it on**. Even then, the camera opens only when you
press the button or ask Claude to look. It takes one shot and closes again.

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
Say the task, say yes to [the plan](#-it-plans-before-it-works), then go live your life.

- *"Compare the three best carry-on suitcases under $300."*
- *"Plan four days in Napa: wineries, food, no rushing."*
- *"Read my project and fix the failing tests."*

Watch each step tick by. When it wants to do something that matters, you get an
**Allow / Deny** card, or you can turn on **auto mode** and let it run. If it has a
question, you pick an answer or just say it.

Give it several jobs and they run side by side. **Agents** lists each one from the
moment you send it, on the glasses and the iPhone: what's running, what's done and when,
and what's **new**. Open one to see how it's doing, or what came out. Files are saved on
your iPhone. Or ask: *"Claude, how are my jobs doing?"*

Agents need a Claude API key. If your Mac is awake, a new job goes there first, on your Claude plan, unless you pick the cloud. Without a key, ask for
slides, a document or research, and your Mac does it.

**Built your own agents?** Anything you deploy to your Anthropic account shows up
under **Agents → Connect**. Tap it once, then call it by name.

</td>
</tr>
</table>

<p align="center">
  <img src="docs/media/done.gif" width="300" alt="Finished: Clawd celebrates"><br>
  <sub>When an agent finishes, Clawd does a victory hop right on your glasses.</sub>
</p>

## 📋 It plans before it works

<table>
<tr>
<td width="25%"><img src="docs/simulation/native/81-plan-question.glass.png" alt="Question 1 of 2: Which cover shows the wrong day? Three answers to pick from"></td>
<td width="25%"><img src="docs/simulation/native/83-plan-ready.glass.png" alt="The plan in four steps, what you get, and that it runs on My Mac, with Go ahead, Change, Cloud and Later"></td>
<td width="25%"><img src="docs/simulation/native/85-plan-offline.glass.png" alt="My Mac is offline: queue it until it's back, or use the cloud now"></td>
<td width="25%"><img src="docs/simulation/native/87-plan-queued.glass.png" alt="Queued: this starts when My Mac is back"></td>
</tr>
</table>

Every new job starts the same way, in Agents, in Code, and for slides and documents. **Nothing runs before you say yes.**

1. **A question or two**, when the answer changes the work. Pick one, say your own, or *"skip"*.
2. **A plan** in a few short steps, and what you get at the end. If it's about a project on your Mac, Claude Code reads that project
   first. It can only look: it can't change or run anything, and it stays out of files that hold keys.
3. **Your changes.** *"Leave the calendar page alone"* brings a new plan, as often as you like.
4. **Where it runs.** On your Mac, or in the cloud. *"Switch it to the cloud"* moves it. Mac offline? It says so, and you can queue the job
   until your Mac is back.
5. **Go ahead**, or *"run it in the cloud"*. Your yes only counts for the plan you just saw, to its last page. With Assistant on it takes a tap.

Not now? **Later** keeps the plan under **Agents**, on the glasses and the iPhone. A queued job starts while the app on your iPhone is
awake: with the glasses on, and up to four hours after. If your Mac takes longer, open the app once it's back.

These go straight through: a question (*"what's left to do in the shop project?"*), a message to a job that's still working or that's
on the display, an agent of your own that you call by name, and anything you ask for *"in Cowork"*, which asks before it sends.

Call a finished job by its name, and it gets a plan again before it goes on in the same session. Name only its project, and that's a new
job.

## 👩‍💻 Code mode: your terminal, on your face (optional)

<table>
<tr>
<td>

Leave Claude Code running at your desk and walk away. Say *"can you look into this
middleware for auth?"*, agree on the plan, and it lands **in that same terminal session**.

If there isn't one open, or you say *"in a new session"*, Claude starts a fresh one.

Set up as many places to run code as you like. One is active, and switching is one
tap or *"Claude, switch to…"*:

- ✨ **Claude coding agent** (easiest). Works in your GitHub repos from Anthropic's
  cloud: branches, tests, pull requests. Use the one the app makes, or deploy
  [your own](agents/README.md).
- 💻 **Your Mac.** The terminal you left open, your recent sessions, new ones, and
  Claude Code cloud sessions. It runs on your Claude plan. Connect it by
  scanning one QR code.
- ☁️ **A cloud VM.** The same thing, always awake.

</td>
<td width="50%"><img src="docs/media/code.gif" alt="Code mode: pick up a terminal session, answer a question, PR opened"></td>
</tr>
</table>

### 🗂️ Ten sessions? Twenty? One board

<table>
<tr>
<td>

If you run Claude Code all day, you don't have one session. You have a wall of them. Code mode opens on **all
of them at once**, the ones that need you first: *"2 need you · 5 working · 3 done."*

| Say | What happens |
| --- | --- |
| *"Claude, what needs me?"* | Opens the first session that's waiting |
| *"Claude, next one"* | On to the next |
| *"Claude, for the shop-api integration, can you add webhooks?"* | Straight to that session, without opening the board |
| *"Claude, tell the checkout one to add Apple Pay"* | The same, another way |
| *"Claude, how's the pipeline report going?"* | Opens it |
| *"Claude, stop the dark mode one"* | Stops it |
| *"Claude, my sessions"* | Back to the board |

If two could match, it shows just those and asks which. Say it or tap it, and your request goes there. The iPhone's Code tab has the same board.

</td>
<td width="50%"><img src="docs/media/board.gif" alt="Every Claude Code session on one board, then one that needs an answer, then the next"></td>
</tr>
</table>

### ⏱️ Long jobs, long requests, long answers

<table>
<tr>
<td width="25%"><img src="docs/simulation/native/53-steps.glass.png" alt="Read 3 files, edited display.cpp, running the tests for 48 seconds"></td>
<td width="25%"><img src="docs/simulation/native/55-desktop.glass.png" alt="The same job as lines from Claude Code on the Mac"></td>
<td width="25%"><img src="docs/simulation/native/51-check.glass.png" alt="A long request as a short list, before it's sent"></td>
<td width="25%"><img src="docs/simulation/native/61-result-long.glass.png" alt="The result in two sentences, with a next prompt and Do it"></td>
</tr>
</table>

- **You see what it's doing**, step by step, and for how long. **Desktop view** shows the same lines as Claude Code on your Mac. If there's
  nothing new for a minute, it says so. If your Mac goes to sleep, it says that instead, and keeps trying.
- **Take your time.** Press **New task** or **Say it** and talk. Pausing doesn't send it: *"send it"* does. A longer request comes back
  as a short list to check first, and Claude Code gets your exact words too.
- **The result comes first**, in a sentence or two, with **Full answer** behind it, and what Claude suggests to do next. **Do it** sends exactly that.
- Leave the screen whenever you like. A job you started from the glasses comes back when it's done. One you only looked at stays where it is.
- An agent's job that your Mac does looks the same. Name one of your projects and it goes to Claude Code there, even from Agents.
- Take the glasses off and the iPhone still tells you when a job is done or needs an OK. It waits half an hour for that OK.
- Jobs from the glasses think at most at the *high* level, even when Claude Code on your Mac is set higher. [You can change that](code-server/README.md#settings).

The board lists every Claude Code session on your Mac, however you started it. What you can do depends on how:

| Started with | See it, and what it last said | Told when it needs you | Talk to it | Allow and Deny |
| --- | :-: | :-: | :-: | :-: |
| `claude-glasses` | ✅ | ✅ | ✅ | ✅ |
| `claude --bg`, or from `claude agents` | ✅ | ✅ | ✅ | At the Mac |
| Your [Claude Projects](#-your-projects-live), in the cloud or on your Mac | ✅ | ✅ | ✅ | ✅ |
| Plain `claude` in a terminal | ✅ | ✅ | At the Mac | At the Mac |

To link every new terminal, [make `claude` mean `claude-glasses`](code-server/README.md#lots-of-sessions). It's one line.

**Your folders.** *"Claude, in the shop project, fix the checkout bug"* goes to whatever's working there, or starts a new
session in that folder on your Mac, once you've agreed on a plan. Part of the name is enough, and so is nearly the right name. *"What's in my photo book
folder?"* goes there too: anything about your folders and files does, since Chat and agents can't see your Mac.
When it isn't clear which project or session you mean, Claude looks at their names and picks one, or asks you.

### 🌟 Your Projects, live

<table>
<tr>
<td width="50%"><img src="docs/simulation/native/112-project.glass.png" alt="A project and its threads, a line for each: one asks which day the cover should show, one is finished, one runs the tests, and five more are done"></td>
<td>

A [Claude Project](https://code.claude.com/docs/en/claude-projects) is one Claude you talk to, and the threads it hands work to. Home has your
projects, a project has its threads, and each says in a few words what it's doing:

- **Orange needs you.** The glasses say so right away, and once more after ten minutes.
- **Green is finished**, or ready for review when it says so. Blue is working, with a ring that fills up as its steps get done.
- **Pinch a thread** to see more, answer it, allow or deny, or steer it. The white button always says who hears you: Claude, the project or
  this thread. **Back** goes up one step.
- They tell each other what they decide, and you can read along.

</td>
</tr>
</table>

*"Claude, tell Photo Book to add page numbers." "What needs me?" "Does Print preview need me?" "Start all of them."* The iPhone has
a **Projects** tab with each project as a star, its threads around it, and the whole conversation. New Projects are made in the Claude app.
[How to connect them](INSTALL.md#7-add-your-projects-from-the-claude-app), and [what a thread sends](code-server/README.md#projects-in-the-claude-app).

### 🔔 It finds you

<table>
<tr>
<td width="50%"><img src="docs/media/away.gif" alt="An approval from a terminal reaches the glasses, and a sleeping laptop offers a switch"></td>
<td>

When Claude needs an OK, has a question or can't finish a job, it comes to you: a card on the
glasses, and an iPhone notification with **Allow**, **Deny** or **Reply** built in.

- In the middle of a meeting or an answer, it waits on the bell, and comes up once you're done.
- A finished job never takes over your view. It's a green dot on the bell.
- Laptop asleep? You see that right away. A new job can wait for it in the queue, or run in the cloud.
- With Assistant on, saying "allow" isn't enough. It takes a tap, because someone
  else could have said it.
- **You see what you allow.** The command is on the card, and **More** turns the page when it's a long one.
  If the request changes while you're talking, your yes doesn't count.

</td>
</tr>
</table>

<table>
<tr>
<td width="50%"><img src="docs/simulation/native/131-notices.glass.png" alt="The list behind the bell: three things that need you, then the news"></td>
<td width="50%"><img src="docs/simulation/native/133-failed.glass.png" alt="A job that didn't finish: why, and Try again, Say it or Later"></td>
</tr>
<tr>
<td align="center"><b>🔔 One bell for all of it.</b> The number is what needs you: jobs, sessions, threads, plans. Pinch it for the list, and <b>Catch up</b> goes through them one after the other</td>
<td align="center"><b>🔁 It says when it didn't work out.</b> Why, in its own words, and another try is one pinch away</td>
</tr>
</table>

The iPhone has the same bell next to the gear, and there you answer right on the list.

## 🐞 Found a bug? Tell it

<table>
<tr>
<td width="25%"><img src="docs/simulation/native/95b-feedback-heard.glass.png" alt="What went wrong? “my timer ran out while I was reading an answer and nothing rang”"></td>
<td width="25%"><img src="docs/simulation/native/98-feedback-question.glass.png" alt="One question: Does it happen every time, or only now and then? Three answers to pick from"></td>
<td width="25%"><img src="docs/simulation/native/99b-feedback-ready-end.glass.png" alt="The last page of what goes on GitHub, with Log it, Change and Later"></td>
<td width="25%"><img src="docs/simulation/native/100-feedback-logged.glass.png" alt="Logged as #41. Continue? Back to “The weather in Lisbon”"></td>
</tr>
</table>

Say *"Claude, I found a bug"* or *"Claude, I have an idea"* on any screen. What you were doing waits, and jobs keep running.

1. **Tell it in your own words.** Claude asks one more question at most, and adds the screen you were on, your last few steps and the
   app's version.
2. **Read exactly what goes out.** It becomes an [issue on GitHub](https://github.com/ckaragitz/claude-for-glasses/issues), which
   everyone can read. So Claude leaves out names, projects, and what you talked about, and your iPhone checks that again.
3. ***"Log it"***, or say what should be different. Nothing goes out before you say so, and with Assistant on it takes a tap.
4. **Continue?** *"Yes"* puts back what you were doing, just the way it was.

Your computer logs it, with the GitHub account you're signed in to there. If it's asleep, the report waits on your iPhone and goes out
once it's back. Without a computer, your iPhone opens GitHub with the report filled in. Something that may be about security never goes
on that page: it stays on your iPhone, and Claude tells you. They're all in **Settings → Feedback**, where you can also type one.

## 📱 The iPhone feels like an iPhone

<img src="docs/media/iphone.png" alt="Four iPhone screens: a greeting with the next meeting, listening, an answer mirrored from the glasses, and two agents at work">

<sub>A drawing of the design.</sub>

- <img src="ios/ClaudeGlasses/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="64" align="right" alt="The app icon: Clawd wearing Meta glasses"> Clawd wears the glasses on the app icon.
- Four tabs, standard controls and one accent color. What you say goes in the field at
  the bottom, in reach of your thumb.
- Chat opens on what's next today, and what's still open with the people in it.
- When there's something on your glasses, the phone shows it too, with buttons to tap.
- Clawd the crab has moods (idle, busy, asking, happy, sleepy), and the starburst
  turns while Claude thinks.
- Type instead of talking, or ask about a photo from your camera roll.
- Your notes and your memory map. Add to it, change it, bring in what Claude knows, or save a copy.
- Agent cards show live steps, approvals and the final report. Confetti when they
  land.
- Close the app and come back: running jobs pick up where they were, and finished ones are still there.
- **Spending in plain sight.** Each agent job stops and asks at $5 (you pick the limit), and
  Settings shows roughly what you've spent today and this month. You can cap a whole day too.
- It stays awake while your glasses are connected, so their buttons work with the iPhone locked. That uses more battery, and
  there's a switch for it in Settings.
- Haptic taps when the answer starts, when it's done and when an agent needs you.
- A plain-English **"What leaves this phone"** page in Settings.

### 💸 What it costs to run

With your Mac connected and awake, most of it runs on your Claude plan and costs nothing extra. With an API key, you pay for what you use. If you're
on Claude Max or Ultra, [your plan's API credits](#use-your-claude-plan) may cover it. These are estimates from list prices, not a bill:

| With your API key | About |
| --- | --- |
| A quick question | half a cent to a cent |
| One that needs a web search | 2 to 4¢ |
| An hour-long meeting, with notes | 50¢ |
| A job for an agent | 30¢ |
| A reviewed slide deck | $1.70 |
| Reminders, timers, lists, heads-ups | nothing, they run on the iPhone |
| Chat, Look, Assistant, plans, code or slides on your own Mac | nothing extra, they use your Claude plan |
| [Claude's voice](#-it-talks-if-you-like) | ElevenLabs bills that, on your plan there |

The model for quick questions was [picked by testing](ios/Eval/README.md). On our test questions the one that answered best was also
faster and about 40% cheaper than the one we'd started with.

#### Use your Claude plan

Some Claude plans come with [monthly API credits](https://support.claude.com/en/articles/17154008-monthly-api-credits-for-max-ultra-and-team-plans).
They work with everything this app does through your API key: chat, meetings and agents.

| Plan | API credits a month (December 2026) |
| --- | --- |
| Max | $100 |
| Ultra | $200 |
| Team | $20 or $100 a seat, shared by the team and capped at $500. An owner claims them |
| Free, Pro, Enterprise | none, so you pay for what you use |

By the estimates above, 100 quick questions a day, 20 hours of meetings, 60 agent jobs and 10 decks come to
about $75 a month.

1. On claude.ai in a browser, open **Settings → Billing → API credits → Link organization**. Choose carefully:
   only Anthropic's support can change it later. New subscribers wait seven days first.
2. Create an API key in that same organization and give it to the app.
3. To never pay more than the credits, leave auto-reload off and don't buy extra ones. When they run
   out, Claude stops answering until the next month's arrive. Unused credits don't roll over.

**Local or Remote.** Once your Mac is connected, there are two places Claude can work:

| | Local | Remote |
|---|---|---|
| What it is | Your Mac, with Claude Code and Cowork | Claude's API |
| What it uses | Your Claude plan | Your API key, so credits |
| While your Mac is asleep | Not connected | Works |
| Agents you built | No | Yes |

You don't need both. With both, **Settings → Local or Remote** shows where Chat, Look, Assistant and documents go.
They start out Local, and the other place fills in when the first can't answer. **Time Local and Remote** there times
plain questions, web questions and photos from your iPhone, and makes the quicker place the default for each. To put everything in one place, press the
**Defaults** button on the glasses until it says **Local** or **Remote**, or say "Claude, switch to Remote". It's on Home, or behind **More**
when your Projects are there. The conversation carries over. Chat on your Mac can only answer and search the web: it can't open your files or run anything.
It can also read your Gmail, if you [turn that on](code-server/README.md#your-email): *"Claude, any new emails from Sam?"*

Work you send to your own Mac doesn't touch these credits. It runs in Claude Code and Cowork, signed in as
you, and counts toward your plan's usual limits. The app itself can't sign in with a Claude account: Anthropic
doesn't allow that in other developers' apps.

---

## ⚡ How it works

<p align="center">
  <img src="docs/media/architecture.svg" width="100%" alt="Architecture diagram: glasses connect to the iPhone over Bluetooth; the iPhone calls Anthropic directly and, optionally, your own computer over a private network, Google Drive and ElevenLabs">
</p>

**The iPhone app is the hub.** The glasses hand it words, taps and the occasional
photo over Bluetooth, and draw what it sends back. The app asks Claude Code on your own Mac, or calls
Anthropic directly with your key. None of our code runs on the glasses, and there's no server of ours in
between.

| Mode | What runs it | What you set up |
| --- | --- | --- |
| **Chat** | Claude's Messages API, called from the iPhone. Or Claude Code on your own Mac, when it's connected and awake | Your Claude API key, or your Claude plan |
| **Look** | The same two places. The photo goes with your question. | The same, and turn on Look |
| **Assistant** | The same two places. The board is updated when people pause. | Nothing more |
| **Plans** | Claude on your Mac, which can read a project but not change it. Without the Mac, the Messages API. | Nothing more |
| **Slides and docs** | Cowork, in the Claude app on your Mac. The glasses start it. A small local connector lets it report back. | Your Mac, unlocked, with the Claude app |
| **…when the Mac is asleep, locked or missing** | A Claude Managed Agent with our design kit, plus Anthropic's PowerPoint, Word, Excel and PDF skills. A second Claude reviews the result. The iPhone downloads the file and can upload it to Drive. | Nothing more. Google Drive is optional. |
| **Agents** | Claude Code on your Mac when it's awake, or a Claude Managed Agent in its own cloud sandbox with files, a terminal and the web. The plan says which, and you can change it. Agents you built always run in the cloud. | Your Claude API key. Connect your own agents if you have them. |
| **Code** | Whichever you pick: a Managed Agent, your Mac, or a VM | A GitHub token, or scan a QR code |
| **Email** | Chat on your Mac, with the Gmail connector of your Claude account | [One setting on your Mac](code-server/README.md#your-email) |
| **Claude's voice** | ElevenLabs, called from the iPhone | An ElevenLabs key, on a paid plan |
| **Feedback** | Claude writes the report, in either place. Your Mac logs it on GitHub, or the iPhone opens GitHub with it filled in. | Nothing. For your Mac to do it, [GitHub's `gh`](code-server/README.md#your-feedback) |

### What happens when you say "Claude, …"

```mermaid
sequenceDiagram
    participant G as Glasses
    participant P as iPhone app
    participant A as Anthropic
    participant M as Your Mac (optional)
    G->>P: speech as text, over Bluetooth
    Note over P: No "Claude"? Dropped on the phone<br/>(unless Assistant is on)
    P->>P: Voice router picks the action
    opt A new job
        P-->>G: a question or two, then a plan
        G->>P: changes, and "go ahead"
    end
    alt Local: your Mac is awake
        P->>M: over Tailscale, with the pairing token
        M-->>P: the answer, or steps, questions and approvals
    else Remote: a question
        P->>A: Messages API, with your key
        A-->>P: thinking, searches, answer (streamed)
    else Remote: a job for an agent
        P->>A: Managed Agents session
        A-->>P: steps, questions, approvals
    end
    P-->>G: one screen at a time
```

<details>
<summary><b>Why an iPhone app and not a web app on the glasses?</b></summary>

Meta supports both. The iPhone app wins for this, for three reasons:

- **It can reach you.** A glasses web app has to stop its microphone and connections
  whenever it's hidden, so it couldn't tell you Claude needs an OK.
- **It can keep a secret.** A web page can't safely hold an API key, so every question
  would go through a server. The iPhone keeps the key in its Keychain and calls
  Anthropic itself.
- **It gets words and buttons.** The phone toolkit hands over finished text and the action
  button. A web app gets raw audio, which needs another company to transcribe it.

The cost: the iPhone has to be nearby, and the app has to be built in Xcode. This repo
also has a simpler [web app version](#web-app--relay) with chat and agents.

</details>

<details>
<summary><b>Does Code mode have to go through the terminal?</b></summary>

No. The terminal link is there for one thing nothing else can do: talk to the session
that's already open on your desk. New work doesn't need it. The coding agent runs in
Anthropic's cloud with nothing to host, and the Mac and VM start their own sessions through
the Claude Agent SDK. All of them speak the same small set of events to the app, so adding
another place to run code means writing one adapter.

</details>

| Do this | To |
| --- | --- |
| Say "Claude, …" | Do anything |
| Action button | Talk, or finish talking |
| Capture button | Take a photo and ask about it. With Assistant on, add it to the board. |
| "Hey Meta, open the Claude app" | Open Claude and start listening, also after you've left it |
| "Hey Siri, open Claude on my glasses" | The same, from the iPhone in your pocket |
| Swipe or D-pad | Move between buttons. **More** turns the page of a long answer. |
| Pinch **Allow** / **Deny** | Answer Claude |
| Back | Go back, or cancel listening. On the home screen it closes Claude, until you open it again. If the iPhone app restarts, it still stays closed for up to 8 hours. Every screen also has a button with a back arrow. |

---

## 🆚 A big step up from Mira

[Mira](https://trymira.com/) is a good pair of glasses built around a different idea: it listens all day and remembers.
This is built for **seeing and doing**.

**The four big differences**

1. **👀 It can see.** Mira has no camera, on purpose. Here you look at something, press a button and ask about it.
2. **🎨 Full color.** Mira's display is green. This one shows color, photos and code.
3. **📊 It finishes the job.** Mira takes notes. This takes the notes, then makes the deck, the doc or the spreadsheet.
4. **🤖 It has a team.** Hand a whole job to Claude agents, each with its own computer in the cloud, and get on with your day.

| | Mira | Claude for Glasses, on Meta Ray-Ban Display |
| --- | --- | --- |
| **Camera** | None, by design | One photo when you ask |
| **Display** | Green, in both lenses | Full color, in the right lens |
| **Sound** | 2 speakers, 2 microphones | 2 speakers, 6 microphones |
| **Apps** | Made with Mira's SDK | Phone apps like this one, and [web apps](#web-app--relay) that run right on the glasses |
| **The AI** | Mira's assistant | **Claude**, on your own key or your Claude plan |
| **Looks things up** | Answers questions | Searches the web while you watch, and shows its sources |
| **Meetings** | Notes, summaries and live help | Notes, live help and who owes what, then a doc or deck from it |
| **Claude Code** | Yes, through Mira's desktop app | Yes: every session on one board, by name, with Allow and Deny on your wrist |
| **Agents** | Works with Claude Code, Codex and others | Those on your Mac, plus Claude agents in the cloud with nothing to host |
| **Control** | A ring | A wristband that reads small finger movements |
| **Make it yours** | An SDK for apps | All of it is here to change |

**Where Mira is better.** It's lighter (39 g against 69 g) and lasts longer (10 to 15 hours, depending on the page, against about 6).
It listens all day without being asked. Its AI is included in the price, where this can use your Claude credits. And having no camera
puts the people around you at ease.

<sub>Checked December 2026 from Mira's own pages and published reviews, as shown in search results, not by using the glasses. Products change, so check before you buy.</sub>

---

## 🔒 Privacy, in plain English

Built for someone who would rather Meta didn't see what he's asking about, and who
wants Claude rather than Meta's AI.

| | The promise |
| --- | --- |
| 🔒 **Straight to Claude** | Questions, answers and photos go from your iPhone to Anthropic, encrypted, with no server of ours in between. If you connect your Mac, they can go through it, over your private network. The only other places are ones you connect: your Google Drive, your GitHub (through Anthropic), your own computer, and ElevenLabs if you give Claude a voice. An agent can also visit websites for a job. This app sends nothing to Meta, and nothing to us except a bug report or idea you've approved. |
| 📁 **Files are yours** | What agents make is saved on your iPhone. It goes to your Google Drive only if you connect it, straight from the phone, and the app can only see files it put there. |
| 💼 **Brand kits stay apart** | Each kit's logo and template are kept on this iPhone. They're added to your own Anthropic account only when an agent makes something with that kit, other jobs never get them, and removing them in the app removes them there. Notes and memory aren't split into work and personal, and it's all your personal Claude account, so check that your company is fine with that. |
| 🌐 **Agents use the web** | On by default: they can search and open any site from Anthropic's computers. They ask before steps that Anthropic's own safety check flags as risky, unless you turn on auto mode. Your computer has a separate auto mode switch. |
| 🎙️ **It listens for its name** | With hands-free on, the app gets the text of what the glasses hear, and throws away anything that doesn't start with "Claude", right on the phone. Assistant is the exception: while it's on, what it hears goes to Claude. A question for Chat already goes to Claude when you pause, before it's sure that you're done. If you go on, that answer is thrown away. You can turn hands-free off. |
| 🧠 **Your memory stays home** | Notes and the memory map are one encrypted file on your iPhone, left out of backups. What was said is never saved, only the notes. Your computer gets a copy of the memory map only if you turn that on, and turning it off deletes the copy. Nothing Claude there wants to add is kept until you say so on your phone. What relates to a question or an agent's job goes to Claude with it, and so do your name, city and what you do, if you've filled them in (those three are part of your iPhone backup). Turning a note into slides sends that note. |
| 📅 **Calendar, if you say so** | Off by default and read-only. The next week goes to Claude only with a question about your schedule. Assistant gets the name of the meeting you're in and who's invited. |
| ✉️ **Email, if you say so** | Off by default, read-only, and only on your own Mac, through the Gmail connector of your Claude account. Claude looks when you ask about your email. The Claude that reads it can't search the web, send anything or start work on your Mac, so an email can't talk it into that. |
| 🌟 **Projects, if you connect them** | Their threads report to your own computer, on one locked address that takes in nothing else. They send titles, steps, messages and questions. When one needs your yes, also exactly what it would do, like a command or the change to a file. No other code or files. |
| 🔑 **Your key stays put** | It's saved in the iPhone Keychain and locked to **this phone**. It never syncs to iCloud. |
| 📷 **Camera off unless you ask** | Look is off out of the box. When it's on, it opens for a few seconds when you ask, takes one photo, then closes. Nothing else it sees is kept or sent, and it doesn't run in the background. The microphone test is the one exception. |
| 🎤 **The microphone test, if you run it** | Settings → Microphone test tries two ways to hear you better. It records only while you run it, for a few seconds each time, and can pick up people near you. Half of it uses the camera, because that's how its sound comes, and its pictures are thrown away. The recordings stay on your iPhone, which also turns them into text, until you delete them. |
| 🔊 **Its voice, if you say so** | Off until you add an ElevenLabs key. Then what Claude says out loud goes to ElevenLabs to become sound: answers or their first line, also about your email, what it asks and plans for a job, its question about a bug report, the report itself if you have it read out, heads-ups, what your Projects ask and answer, and the names of jobs, threads, reminders and meetings. Never code or commands. ElevenLabs keeps it under your account's settings there. |
| 🐞 **Feedback, if you log it** | A report goes on GitHub, where everyone can read it, with your account's name on it. You read the exact text first, and nothing is posted before you say so. What you said in your own words only goes to Claude, and is deleted from your iPhone once the report is logged. |
| 🚫 **Toolkit analytics off** | The app opts out of the Meta developer toolkit's analytics and crash reports. |
| 🧹 **Nothing piles up** | Chats are never saved: they're gone when the app closes, and Claude starts fresh after 15 quiet minutes. Agent jobs stay on your iPhone until you dismiss them, which also deletes them from your Anthropic account. If that can't be done right then, it tries again later. News behind the bell goes after three days. |
| 🗑️ **Erase everything** | One button clears the iPhone (notes, memory, keys, sign-ins) and deletes what this app made in your Anthropic account. If anything couldn't be deleted, it says exactly what. Files you saved and Anthropic's own short-term records aren't covered. |
| 🎓 **Not used for training** | Under Anthropic's commercial API terms, your API traffic isn't used to train models by default. What goes through your own Mac uses your Claude account, so that account's privacy settings decide. |
| 🧑‍💻 **Code mode stays scoped** | Off unless you set it up. The GitHub token sits in the Keychain and is handed only to Anthropic's vault and git proxy, never to the agent's sandbox. Removing that destination deletes the vault too. With your own computer, your Claude sign-in never leaves that machine, and the phone reaches it over your private Tailscale network with a pairing token. |
| 👀 **Checkable** | Settings lists exactly what leaves the phone, and every line of code is in this repo. |

**What it can't promise.** The glasses are still Meta hardware, running Meta
software, and they pair through the Meta AI app. This app controls what *it* does,
not what Meta's own software does. Meta's speech feature turns your voice into
text: the app receives only the text, except in the microphone test, but where that conversion happens is up to
Meta's software. "Hey Meta" is Meta's wake word. Saying "Hey Meta, open the Claude app"
hands over to Claude, and from then on your questions go to Claude. Take five
minutes in the Meta AI app's privacy settings and turn off what you don't want.

---

<details>
<summary><b>🖼️ Every glasses screen</b>, rendered through the lens</summary>

![The app's glasses screens, simulated through the lens](docs/simulation/native/sheet.png)

*The native app's real glasses screens, rendered at the display's 600×600 in the type sizes of
Meta's own preview, and composited the way an additive display looks through the lens (black is
see-through).*

</details>

---

# 🛠️ For builders

**Status:** it runs. The app is built in Xcode 27 and used on an iPhone 16 Pro Max with real Meta Ray-Ban Display glasses, with Claude Code
on a Mac. The newest parts haven't been on the glasses yet, so here's what has been tried where:

| | Works | Not tried yet |
| --- | --- | --- |
| **On real glasses** | Connecting and leaving, moving between buttons and pinching them, spoken questions, Look, switching between Local and Remote, finding the right project by name, asking about new email, the bell when something needs you | Assistant, plans, the job list and progress screens, long requests, Claude's voice, reporting a bug by voice, the screens of your Projects, the list behind the bell, staying closed when the iPhone app restarts, the action and capture buttons, "Hey Meta", the microphone test |
| **In the iPhone simulator, with Meta's simulated glasses** | The job list. A job from the first question to the plan, the yes and the result, and one that waited in the queue. Claude's side was scripted. | |
| **With real Claude** | Chat and Look, on a Mac and with an API key. An open terminal, approvals, questions, alerts and the list of sessions. Questions and plans for a task. A real Project whose threads report to the Mac, with a question and a yes | An agent's job in the cloud, such as a deck from start to finish. Cowork in the Claude app, messages to background sessions, Claude Code cloud sessions, sharing memory with the Claude app, writing a bug report, saying something to a whole Project |
| **With other services** | Reading Gmail, from the Mac | Google Drive, ElevenLabs, logging a report on GitHub, and the agent's files in Microsoft Office itself |

The tests use stand-ins for Claude, Google, GitHub and ElevenLabs, and run on [every pull request](#changing-it). The design kit's sample files were
built, looked at and pass a format check. Have the glasses? The [open questions](https://github.com/ckaragitz/claude-for-glasses/issues?q=is%3Aissue+is%3Aopen+label%3Aspike)
say what to try.

Meta's speech feature is experimental for now. It works for your own glasses in developer
mode, but can't go into an app released to the public.

### Two ways to run it

| | **iPhone app** (recommended) | **Web app + relay** |
| --- | --- | --- |
| Folder | `ios/` | `glasses-app/` + `relay/` |
| Where Claude is called from | The iPhone, directly, or your own Mac | Your relay server |
| API key lives | In the iPhone Keychain. Optional with a Mac | On the relay |
| Voice | Meta toolkit speech | Glasses dictation |
| Look (camera + Claude vision) | Yes, opt-in | No |
| Agents with approvals | Yes | Yes |
| Server to host | None | The relay |

```
iPhone app:   glasses ──Bluetooth──▶ iPhone ──HTTPS──▶ api.anthropic.com
 with a Mac:  glasses ──Bluetooth──▶ iPhone ──Tailscale──▶ Claude Code on your Mac
Web app:      glasses ──HTTPS──▶ relay ──▶ api.anthropic.com
```

**Setting it up for yourself?** Follow [the checklist](INSTALL.md), from the box to your Mac and Projects. Or clone this repo, open Claude
Code in it and type `/setup-glasses`, and Claude walks you through.

### iPhone app

[`ios/README.md`](ios/README.md#set-up) has the seven steps. In short: verify a Meta developer account, turn on Developer Mode in the Meta AI app, set your
Apple team and your own bundle ID in `project.yml`, make the project with `xcodegen`, and press Run. The app then asks for your
API key, which is optional once your Mac is connected, and connects the glasses. Your Mac, Google Drive and your own agents are set up in
**Settings → My Claude**. A free Apple account is enough to try it, but the app stops opening after 7 days until you press Run again.

### Connect a Mac or a VM (optional)

[`code-server/`](code-server/README.md) is a small helper that links the glasses to the Claude app and to your own Claude Code. You need Node 22 or newer, and [Tailscale](https://tailscale.com/download) signed in on both the Mac and the
iPhone. On the Mac:

```bash
cd code-server && ./deploy/mac/install.sh
```

```bash
tailscale serve --bg 8787
```

```bash
npm run pair
```

Point the iPhone's camera at the code. To let the Claude app talk to your glasses and use your memory, run this too and reopen it:

```bash
npm run cowork
```

After an update, run `./deploy/mac/install.sh` again and put the new app on the iPhone too. The two belong together: planning a job, for
example, or logging a bug needs both.

To ask about your Gmail, [turn it on](code-server/README.md#your-email) on the Mac. It's one line in the helper's settings.

For an always-on Google Cloud VM, use `code-server/deploy/gcp/`.
Talking to an open terminal uses Claude Code *channels*, a research preview that an Owner has to turn on for Team and
Enterprise plans.

### Save files to Google Drive (optional)

In **Settings → My Claude → Google Drive**, paste a Google client ID and sign in. The screen walks through making one. It's
a one-time step in Google Cloud: turn on the Drive API, make an iOS client with this app's bundle ID, and publish it, because Google signs you
out weekly while it's in testing.

### Deploy your own agents (optional)

[`agents/`](agents/README.md) has a coding agent you can change and deploy with `ant apply`, and explains what makes any
Managed Agent work well on the glasses.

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
3. Set `RELAY_TOKEN` to a long random string (`openssl rand -hex 24`). With a real key, the relay won't start without one of at
   least 16 characters. Build the app, then serve it
   from the relay over HTTPS: `STATIC_DIR=../glasses-app/dist npm start`
   behind any HTTPS host.
4. On the phone, open the Meta AI app and go to Devices → Display glasses
   settings → App connections → Web apps → Add a web app. Enter the name
   `Claude` and the URL `https://<your-relay>/?token=<RELAY_TOKEN>`. The app
   saves the token on the glasses and removes it from the URL.

### Tests and simulations

```bash
cd relay && npm test                      # relay: mock flows + live mapping vs a fake Claude API
cd ios/ClaudeKit && swift test            # iPhone engine: chat, vision, agents, plans, Code mode, voice (first: npm ci in relay/ and code-server/)
cd code-server && npm test                # Mac helper: auth, approvals, plans, email, feedback, picking up keyboard sessions
node ios/Eval/run.mjs --variant mine      # ask Claude the test questions and grade the answers (uses your Claude plan)
ios/GlassesSim/simulate.sh                # render the native glasses screens to docs/simulation/native
docs/media/make-media.sh                  # rebuild the README GIFs from the clips and renders
python3 docs/media/make-diagram.py        # redraw the architecture diagram
```

### Changing it

**Found a bug, or have an idea?** [Tell your glasses](#-found-a-bug-tell-it), or open an [issue](https://github.com/ckaragitz/claude-for-glasses/issues/new/choose). The
[issues](https://github.com/ckaragitz/claude-for-glasses/issues) are the queue for all work here, for people and for Claude. One labeled `claimed` is
being worked on. Everyone can read them, so leave out keys, private names and anything about a security hole.

Every change goes to `main` through a pull request, also the owner's and Claude's own. It says `Closes #12` for the issue it settles. GitHub then runs the first three tests above and
builds the iPhone app and the web app ([`ci.yml`](.github/workflows/ci.yml)). None of it needs keys or secrets.

- [`CLAUDE.md`](CLAUDE.md) says how to claim an issue, what's in which folder and what to run before you push. Claude Code reads it by itself, so you
  can also ask it to look through the issues.
- Setting the app up changes `ios/ClaudeGlasses/project.yml` for your own Apple team. Keep that change on your Mac. The checks fail if it
  gets in.
- The checks have no iPhone and no glasses, so say in the pull request what you tried on real ones.

Brand assets and their sources are listed in
`glasses-app/src/assets/brand/README.md`.
