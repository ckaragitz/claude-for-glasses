# Claude for Glasses: iPhone app

A native iPhone companion that puts Claude on Meta Ray-Ban Display glasses with
Meta's Wearables Device Access Toolkit (DAT 1.2.0). The phone talks to the Claude
API directly with your own key. No server is needed.

| Folder | What it is |
| --- | --- |
| `ClaudeKit/` | Swift package: Claude Messages streaming (thinking, web search, fallbacks, photos), Managed Agents (approvals, auto mode, reviewed deliverables, session deletion), the design kit agents use for slides, documents and flyers (`Studio/`), the wearer's brand kits (`Brand.swift`), demo mode and the Markdown layout used on the glasses. Pure Foundation and tested. |
| `ClaudeGlasses/` | The app: glasses screens (Display DSL), the DAT connection (display, speech, inputs, camera, "Hey Meta" launch) and the SwiftUI phone app. |
| `GlassesSim/` | Renders the app's real glasses screens to PNGs on any machine, for design review. |

## What it does

- **Voice**: say "Claude, …" while the glasses are connected, press the action button, or use "Hey Meta, open Claude".
  `VoiceRouter` in ClaudeKit turns the words into an action on the phone, with no model call.
- **Claude's voice** (opt-in): `Speaker` streams ElevenLabs speech to the glasses while it's being made. `SpokenWords` in ClaudeKit decides
  what's said and what stays on the display, and tells Claude's own voice from the wearer's, since the microphone hears both.
- **Chat**: live thinking summary, web searches and the answer. Long answers are paged, the key fact is shown big.
- **Look** (opt-in): one photo, then your question about it.
- **Assistant**: a live board while you talk, a suggestion when it matters, photo capture, finished notes, a memory map, and hand-offs to a
  document, a deck or an agent.
- **Everyday**: reminders and timers (iOS notifications, so they ring with the app closed), a to-do list and memory by voice, and
  a daily brief from the iPhone calendar (opt-in, read-only).
- **Heads-ups**: a good morning, a word before a meeting with someone you owe something, and an offer to remind you of what you
  promised. Worked out on the phone, with no model call. Assistant pauses for phone calls.
- **Files**: a deck or document an agent makes is downloaded, previewed and shared from its card, and saved to Google Drive if
  connected.
- **Plans**: a new job for an agent or Claude Code, or a deck or document, is a `PlannedTask` (ClaudeKit) until they say yes. It has up to two
  questions, a plan they can change, and a place to run: the computer, the cloud, or a queue until the computer is back. `TaskPlanner`
  has the prompts. On the computer, `POST /v1/plan` in `code-server` reads the project with tools that can only read. `AppModel+Plan` ties it
  to voice, the buttons and the phone's cards. Plans are written down, so they're still there after the app closes, and never start twice.
- **Agents**: Managed Agents, built-in or your own (**Agents → Connect**), with approvals and questions on the glasses. Each job has a
  spending limit, and so can each day. Jobs are written down, so they carry on after the app closes, and one
  that finished in the meantime is marked as new. The list also has documents, and tasks that went to a project of theirs.
- **Code** (optional): any number of destinations, one active. A coding agent, your Mac or a VM through
  [`code-server`](../code-server/README.md).
- **Projects**: Claude Projects with their threads, as the helper on their computer puts them together (`code-server/src/boards.ts`). `Projects`,
  `ProjectPhrases` and `ProjectTree` in ClaudeKit know what they say, what needs a word and when. `ThreadArt` holds the pictures as shapes, so
  the glasses (`ProjectScreens`), the iPhone (`ProjectsView`) and the simulator draw the same circles. On the glasses it's three steps: Home, a
  project, a thread. Each has where they are on top, places to go into below, a white button that names who hears them, and Back as the last one.
  `AppModel+Projects` ties it together. A picture is only sent when something they can see has changed (`GlassesScreens.visible`), since each
  one moves the focus.
- **Feedback**: "Claude, I found a bug" on any screen starts a `FeedbackReport` (ClaudeKit). `AppModel+Feedback` keeps what was up (`Held`) and
  puts it back after. `FeedbackWriter` has the prompt, `PrivateDetails` takes out what's private once more on the phone, and only a yes to the
  exact text sends it. `POST /v1/feedback` in `code-server` logs it on GitHub. While no computer is awake it waits in the library file.
- **Notifications**: the bell on Home and beside an answer, and one list of everything that needs them and what's new, wherever it's from.
  `NoticeBook` in ClaudeKit keeps when each one came and whether they've seen it. `AppModel+Notices` tells it what's going on and says what may
  come up: something that needs them takes the display only while they're free, one at a time, and news never does. "Later" puts off all that's
  waiting, so one card doesn't make room for the next. An answer that's up counts as being read for two minutes. The iPhone has the same list
  (`NotificationsView`), with the answers right on it.
- **Alerts**: cards on the glasses and local iPhone notifications with Allow, Deny and Reply. They're made on the phone, so they
  arrive while iOS keeps the app running, which it does while the glasses are connected. Reaching you after iOS has
  closed the app would need a push server, which this project doesn't have.
- **Phone**: a live mirror of the glasses, a composer (type, or ask about a photo
  from your library), agent cards with approvals and follow-ups, and Settings.

## Set up

1. Install Xcode 26.4 or later from the App Store, and [Homebrew](https://brew.sh). Then get the code:

   ```bash
   git clone https://github.com/ckaragitz/claude-for-glasses && cd claude-for-glasses
   ```

2. Get your developer account verified, then turn on Developer Mode. Meta has required this since December 9, 2026.
   - Sign in to the [Meta Wearables Developer Center](https://wearables.developer.meta.com/) and open **Team → Verification**. One person
     verifies with a government photo ID and a selfie. Meta says most decisions take a few minutes.
   - Under **Team → Members**, press **Connect** on your row, enter the email of the Meta account the glasses are paired with, and
     accept the link while signed in to that account.
   - Pair the glasses in the Meta AI app. Then in **Settings → App Info**, tap the version number five times and switch on
     **Developer Mode**. Without it the app can't connect. A glasses update can switch it off again.

   Meta explains it in [Developer account verification](https://wearables.developer.meta.com/docs/develop/verification/).
3. In `ios/ClaudeGlasses/project.yml`, set `DEVELOPMENT_TEAM` to your Apple team ID and change `PRODUCT_BUNDLE_IDENTIFIER` to one
   of your own, like `com.yourname.claude`. Leave `META_APP_ID` and `CLIENT_TOKEN` empty: that's what keeps Meta's toolkit in
   developer mode. On a free Apple account, also delete the `entitlements` block (the comment there says what you lose).
4. Make the Xcode project and open it:

   ```bash
   brew install xcodegen && cd ios/ClaudeGlasses && xcodegen && open ClaudeGlasses.xcodeproj
   ```

5. On the iPhone, turn on **Settings → Privacy & Security → Developer Mode**. Plug it in and press **Run** in Xcode. If iOS blocks
   the app, trust it under **Settings → General → VPN & Device Management**. On a free Apple account it stops working after 7 days,
   so press Run again.
6. The app walks you through the rest: a Claude API key from [platform.claude.com](https://platform.claude.com/settings/keys) (add
   credit there first), then **Connect glasses**, then your voice. With your Mac connected, the key is optional. The demo only runs on simulated glasses.
7. Say *"Claude, what can I say?"* Leave the app open in the background. Swiping it closed turns Claude off.

According to Meta's docs, the action and capture buttons and "Hey Meta, open Claude" also need approval in the Meta Wearables Developer Center.
"Claude, …" and the buttons on the display don't.

### Sharing it, and Meta's review

- **With a few people:** a private [release channel](https://wearables.developer.meta.com/docs/develop/dat/set-up-release-channels/) takes up to 100 invited testers, and they
  don't need Developer Mode or their own verification. Create the project in the Developer Center, then set `META_APP_ID` and `CLIENT_TOKEN`.
- **With everyone:** Meta [reviews each version](https://wearables.developer.meta.com/docs/develop/dat/submit-and-publish/) first, and doesn't publish apps that use experimental features. This
  one uses four: the buttons and swipes, the toolkit's speech, "Hey Meta, open Claude", and full-quality photos. Claude's name and logo also belong to
  Anthropic, so a public release would need its permission.

No glasses yet? Open **Settings → Try it without glasses** to use Meta's
simulated Ray-Ban Display and its display preview.

## Models and cost

Quick questions and Assistant's live board use Claude Sonnet 5.6. Agents, code and finished notes use Claude Opus 5.5.
[`Eval/`](Eval/README.md) has the measurements behind that, and the commands to run them again. The names are in `ClaudeConfig`.

## Privacy, in detail

| Data | Where it goes |
| --- | --- |
| Questions, answers, Look photos | iPhone → `api.anthropic.com` with your key. With a computer connected and awake, they go to Claude Code there first, over Tailscale, on your Claude account, and that account's privacy settings apply. **Local or Remote** in Settings changes that. |
| API key | iPhone Keychain, this device only (`…AfterFirstUnlockThisDeviceOnly`), never iCloud. |
| Voice | Transcribed by the DAT speech capability. Only the text reaches the app. With hands-free on, text that doesn't start with "Claude" is dropped on the phone, unless Assistant is on. A question for Chat goes out when you pause, before it's sure that you're done. If you go on, its answer is dropped. |
| The microphone test (Settings) | Sound from the glasses, recorded only while a round runs, about 9 seconds each. It can have people near you in it. Kept on the iPhone in a protected folder that's excluded from backups, one recording for each round, and turned into text there (`requiresOnDeviceRecognition`). "Copy the results" has the numbers and none of the words. Deleted with its own button or with everything else. |
| Claude's voice (optional) | What Claude says out loud goes iPhone → `api.elevenlabs.io` with your ElevenLabs key, which is kept in the Keychain like the API key. That's answers or their first line, what it asks and plans for a job, its question about a report, the report if you have it read out, heads-ups, what your Projects ask and answer, and the names of jobs, threads, reminders and meetings, never code or commands. ElevenLabs keeps the text and the sound under your account's settings there. |
| Assistant | What it hears goes the same way as questions, to keep the board. The transcript lives in memory and is dropped at the end. |
| Notes, memory, reminders, job list, notifications, spending | One protected file on the iPhone, excluded from backups. News goes from the notifications after three days. That something was dismissed is kept for 90, without its name, so it doesn't come back. For a project's thread the file only has which one it was and whether it was seen. Memory entries related to a question, or to a job for the built-in agent, are sent with it. A question about yourself takes up to 12,000 characters of them. |
| Memory on your computer | Off by default. While Memory → Use on my computer is on, your computer keeps a copy for the Claude app and Claude Code there. Turning it off, disconnecting the computer or erasing everything deletes it. What Claude there wants to add is kept only after a yes on the iPhone. With Keep in step every day on, a daily task in the Claude app reads that copy, adds what's missing to Claude's own memory in your account, and sends back what's missing here. Plainly new facts from it are saved right away and listed with an undo. So that what you undo, drop or forget doesn't come back by itself, the iPhone keeps marks of its words, not the words. |
| Projects (optional) | Their threads report to your own computer: titles, steps, messages, questions and links to what they made, and exactly what one would do when it needs your yes, like a command or the change to a file. Your computer keeps two weeks of it, and the iPhone gets it from there and keeps it in memory only. What you answer goes the same way back, and to Claude through your own account. |
| Feedback you log | A public GitHub issue, from your own computer with the `gh` signed in there, or from GitHub's own page on the iPhone. Only the text you've read and said yes to. What you said goes to Claude to write it, stays in the protected file, and is deleted once the report is logged. The last few steps in it are only kinds of screens and requests, kept in memory. |
| About you | Name, city and what you do, if filled in. Kept in the app's settings, which iPhone backups include. Sent with questions and jobs for the built-in agent. The city also goes to Anthropic's web search. |
| Calendar | Off by default, read-only. The next week is sent with questions about your schedule. Assistant gets the current meeting's name and invitees. |
| Camera | Closed unless Look is on *and* you ask for a photo, or you run the camera half of the microphone test, which throws the pictures away. Opened as a small video stream for a few seconds, because that's how one photo comes through over Bluetooth, then closed. Only the photo is used. Camera permission is asked only when you turn Look on, or for that test. |
| DAT analytics / crash reports | Opted out in `Info.plist` (`MWDAT > Analytics` and `MWDAT > CrashReporting`, `OptOut = YES`). |
| Chat history | In memory only. Resets after 15 quiet minutes or "Start a fresh conversation". |
| Agent sessions | Kept on your Anthropic account until dismissed. Dismissing deletes them by default, and retries later if it can't reach Anthropic. |
| Erase everything | Clears the iPhone and its Keychain, revokes Google Drive, and deletes this app's sessions, agents, environments, skills and vaults from the account. It lists anything left over. A fresh install also clears keys left behind by an earlier one. |
| Web search | On for answers and agents. Turn either off in Settings. Searches go through Anthropic's search tool. With it on, an agent's sandbox can also reach any site. |
| Files agents make | Downloaded to the iPhone (Files → On My iPhone), left out of backups. The copy on Anthropic is deleted with the session. |
| Google Drive (optional) | Files go iPhone → `googleapis.com` with the `drive.file` permission, which only covers files this app made. The sign-in is kept in the Keychain and revoked when you disconnect. |
| GitHub token (Code mode, coding agent) | iPhone Keychain, this device only. Stored in an Anthropic vault for GitHub's MCP server and passed to Anthropic's git proxy for the repo mount. The agent's sandbox doesn't see it. Removed when you turn Code mode off. |
| Code server pairing token (Code mode, your Claude Code) | iPhone Keychain, this device only. Sent only to your own server. Your Claude sign-in stays on that machine. |

Anthropic doesn't train on API inputs or outputs by default under its commercial terms. What goes through your own computer uses your Claude account instead.

The glasses and the Meta AI app are Meta software, and this app can't change what
they do on their own. Review the Meta AI app's privacy settings. If you want Claude
over Meta AI, use "Hey Meta, open Claude" and keep using Claude from there.

## Motion

On the glasses:
- A 2-second intro plays when the glasses connect or when you open Claude by voice. A short "agent finished" moment plays when an agent completes. Both are stepped through as still frames (`Resources/Clips/`, 12 a second), made from the real brand assets, because the display's video player only accepts web addresses. You can turn them off in Settings → Glasses.
- One thing moves at a time, and words never do. While it listens there's a drawn wave, calm until you speak. While it works, the mode's mark moves: the starburst breathes, Clawd hops, the rings turn, the terminal's cursor blinks. Assistant holds still while it's only listening.
- Everything is a two-second loop of 24 still frames, made to have no jump at the seam (`Clips/make-marks.mjs`). Only the simulated glasses play them. Each frame replaces the whole screen, which makes the buttons blink on real glasses, so those stay still and get at most two updates a second.
- Code is drawn as a picture (`CodePicture.swift`), because the display's text has no monospaced font: colored, broken before `&&` and `|`, with edits as a diff. The layout and colors are in ClaudeKit (`CodeBlock.swift`), and the iPhone uses the same ones.
- If a frame can't be sent, the app goes straight back to the normal screen.

On the iPhone:
- It uses the system's tab bar, large titles, type, colors and symbols, and Liquid Glass on the field when the iPhone has it.
- Clawd has moods: idle bob, working scuttle, asking tilt, happy hop, sleepy Zzz.
- The starburst turns and breathes while Claude works.
- Thinking text shimmers, and answers stream with a cursor.
- Approvals pulse softly, and there are haptics for the first word, the answer, approvals and finished agents.
- Everything respects Reduce Motion, which stills the glasses too.

Each mode's mark (`mark-code-*`, `mark-assistant-*`) is composited from the real starburst by `Clips/make-marks.mjs`.

Regenerate the clips with `node ios/ClaudeGlasses/Clips/make-clips.mjs`. This needs ffmpeg, and `npm install && npx playwright install chromium` in `glasses-app/`.

## Develop

```bash
cd ios/ClaudeKit && swift test        # needs `npm install` in relay/ for the fake Claude API
```

```bash
ios/GlassesSim/simulate.sh            # writes docs/simulation/native/*.glass.png and sheet.png
```

`GlassesSim` compiles `ClaudeGlasses/Sources/Glasses/GlassesScreens.swift`
against an HTML stand-in for the Display DSL with the same API, so any change to the
screens can be reviewed as images without a device. Meta's real renderer will
differ in fonts and spacing. Check on the glasses, or with the simulated-glasses
preview in the app.

**On real hardware:** the app runs on an iPhone 16 Pro Max (iOS 27.3.1) with Meta Ray-Ban Display glasses, built in Xcode 27.3
against DAT 1.2.0. Connecting, leaving, moving between buttons, pinching them, asking a question by voice, Look, switching between Local and Remote,
finding the right project by name and asking about new email work there. Assistant, plans, the job list and progress screens, long requests, Claude's voice,
reporting a bug by voice, the bell and its list, staying closed after the app restarts, the action and capture buttons and "Hey Meta, open Claude" haven't been tried on them yet. The [main README](../README.md#%EF%B8%8F-for-builders) has the whole list.

ClaudeKit, the glasses screens and the app's logic (`AppModel*.swift`) compile on Linux with Swift 6. The SwiftUI views have been
type-checked there too, against stand-ins for Apple's frameworks and Meta's real 1.2.0 interfaces.

Every picture that's sent replaces the whole screen, and the focus goes back to the first button. While something works there's news every few
seconds, and then nothing but that button can be pressed. So a new picture needs a reason: `GlassesScreens.visible` has what's on Home, the
lists and the screens of Projects, and only when that changes it's drawn right away. What everything is doing at the moment is in `steps`, and
waits up to 20 seconds, or 10 on a thread's own page. When you put something new on one of those screens, add it to one of the two. Rows
that are at work must not trade places either. A job's own page is in `visible` while it works, and its steps come with its clock,
every 10 seconds, so that Stop can be reached.

A button with an icon shows its word only while it has the focus, at least in Meta's simulated glasses. So only the button that starts with
the focus has one, and the others are just a word. `GlassesSim` draws it that way too.

The toolkit's speech runs for about a minute at a time and then goes silent while its state stays `started`
([Meta's issue 360](https://github.com/facebook/meta-wearables-dat-ios/issues/360)). `GlassesController` starts it again every 45 seconds, and when Talk is pressed late in a run.
It can also stop, or hang while it starts or stops, without anything else happening, and a photo needs it off. So `HearingWatch` looks every two
seconds whether it hears, starts it again if it should and doesn't, and until then the display doesn't ask for "Claude, …". The log says why
the microphone is off each time that changes.

The glasses often write "Claude" as "cloud", "cloth" or "clod", and the toolkit takes no list of expected words. `CalledByName.swift` has what
counts as the name anyway: one of those words with a pause or a request after it, not "cloud storage". For each thing it hears, the log says
whether it was for Claude, where the name was (`first`, `alike`, `later` or `no`) and how long it took, and never the words. When only such a
word was said, `NamePause` brings up the listening screen after half a second, because it takes the glasses longer to call the sentence over. It
goes away again if what follows isn't for Claude. For a voice that comes out as yet
another word, Settings shows what the glasses write, and the wearer can say that it was "Claude" (`LearnedName.swift`).

Nobody presses Enter when they speak, and the glasses only say that a sentence is over about 2 seconds after the last word. So the app judges
it from the words (`Turn`). A question for Chat that's plainly whole, like "What's the weather in Lisbon?", counts after 1.2 seconds without a
new word. Everything else waits 2, because a shorter wait cuts people off when they pause. "What's the weather in" waits for the rest until about
4.5 seconds after the last word. The glasses call it over before that and write the rest as a sentence of its own, so the app puts the two together
(`Turn.stopsShort`, `Turn.whole`). Not in a meeting, where the next sentence may be anyone's, and not on a plan or a report, where "Plan A" is a whole
answer. The price is that a question that really ends on such a word, like "What is a boat hook for?", waits that long too.

So that they don't wait for nothing either, a question for Chat already goes out while it isn't sure yet (`HeadStart`), after 0.4 seconds or 1,
with nothing new on the glasses. When they go on, that answer is dropped and the whole question goes out. Claude doesn't search the web before
the question counts: the computer holds the search until then, and with the API key a question that clearly needs one waits on the phone.
`EarlyStarts` limits how many go out for nothing. Anything that does something, like a reminder or work for Claude Code, waits until it's sure.

They may still go on right after a question counted: "… in Lisbon", and then "on Friday". Until 2 seconds after the last word that takes the
answer back, and it listens on as if the question had never counted (`MayGoOn`). Only words that can hardly begin a sentence do that
(`Turn.isMore`), so "Mike, did you call Steve?" from the next table doesn't. Work that Chat passes on to Claude Code waits until nothing can be taken back any more. The log says how much of a
head start an answer had, how long after the last word its first words came, and when one was taken back.

Pressing the button sends it sooner, but the glasses write a little later than people speak. So it goes once no new word has come for 0.8 to 2
seconds, depending on how done it sounds, and after a second and a half at the latest. The display says "Sending…" until then. Pressing again
sends it right away. What has been sent is cut off from what's heard after that (`Spoken.more`), because the same sentence can go on with
Claude's answer, or with the next "Claude, …".

The toolkit's speech gives words and never the sound. To know sooner when someone has finished, or who is talking, Talk would need the sound, and
there are two ways to get it. **Settings → Microphone test** (`MicTest` in ClaudeKit, `Microphones.swift`) tries both on real glasses:

- **Call microphone**: the glasses as a Bluetooth headset. It's aimed at the wearer, 8 or 16 kHz, and sound to the glasses drops to the quality of a
  call meanwhile. iOS may refuse to start it from the lock screen.
- **Camera sound**: comes with the camera's video and not without it. It hears everyone, and Claude's voice stays as it is. Meta calls it a beta.

Each round checks how soon the first sound comes, whether the display stays, what of a fixed sentence arrives, and how Claude's voice sounds
meanwhile. Nothing else uses this sound yet. The whole app shares one `AVAudioSession`, so set its category only through `Sound`: while the call microphone is on
(`Sound.calling`), going back to `.playback` would end it.

Every new picture on the display replaces its buttons, and a press on a button that was just replaced is lost. So while they talk, new words
don't come up one by one. They come up when they pause, and every 3 seconds while they don't (`LiveWords`). The iPhone shows them right away.

iOS pauses the app when the phone is locked or another app is open, even with the Bluetooth background modes Meta asks for. The glasses keep
showing the last screen, but a press on it goes nowhere. So while the glasses are connected the app plays silence (`StayAwake`), mixed with
other sound. It can only start while the app is open in front, so it also starts there without glasses, and goes on for ten minutes after
the app left the screen, for glasses that are put on later. Once iOS has paused the app, nothing hears "Claude" until it's opened on the
phone again. It costs battery, it can be turned off in Settings, and Apple's review wouldn't accept it in the App Store.
