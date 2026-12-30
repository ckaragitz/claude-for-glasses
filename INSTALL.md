# Setup checklist

Everything from the box to Claude in your view, in order. Tick as you go.

**Have Claude Code already?** Let it walk you through. Run these one at a time, then type `/setup-glasses`:

```bash
git clone https://github.com/ckaragitz/claude-for-glasses ~/claude-glasses
```

```bash
cd ~/claude-glasses && claude
```

**You need:** the glasses and Neural Band, charged · an iPhone on iOS 17.2 or later · a photo ID · your Meta, Apple and Claude passwords ·
a Mac with Xcode to put the app on the iPhone. It can be someone else's Mac.

After Part 4 the glasses are running. Parts 5 to 7 add your Mac, Claude Code and Projects.

## 1. Pair the glasses

Use your own Meta account. The glasses pair with one account at a time, and switching later means a factory reset.

- [ ] Install the Meta AI app and pair the glasses. [Meta's setup guide](https://www.meta.com/help/ai-glasses/621680547224505/)
- [ ] Pair the Neural Band. The app does this as its last step.
- [ ] Install every update it offers. Do it now, because an update can switch Developer Mode back off.

## 2. Get verified with Meta

Meta requires this before your own apps can run on the glasses. Most decisions take a few minutes. Names on screen may differ slightly.

- [ ] Sign in to the [Wearables Developer Center](https://wearables.developer.meta.com/) with the same Meta account as the glasses. Create a team if it asks.
- [ ] **Team → Verification:** choose the individual option. Your name must match your ID exactly. [Meta's guide](https://wearables.developer.meta.com/docs/develop/verification/)
- [ ] **Team → Members → Connect**, on your row: enter the email of the Meta account on the glasses, open the link it gives you, and accept.
- [ ] In the Meta AI app, open **Settings → App Info**, tap the version number five times, then switch on **Developer Mode**.

## 3. Put the app on the iPhone

On the Mac with Xcode. Skip to Part 4 if someone has already put the app on your phone.

- [ ] Join the [Apple Developer Program](https://developer.apple.com/programs/enroll/) ($99 a year). Approval can take a day or more. Without it, the app stops after 7 days and photos can be slow or fail.
- [ ] Install [Xcode](https://apps.apple.com/app/xcode/id497799835) 26.4 or later and open it once. Then install [Homebrew](https://brew.sh).
- [ ] Get the code, if you haven't yet:

  ```bash
  git clone https://github.com/ckaragitz/claude-for-glasses ~/claude-glasses
  ```

- [ ] Open `ios/ClaudeGlasses/project.yml` and change two lines. `DEVELOPMENT_TEAM` is your Apple team ID. `PRODUCT_BUNDLE_IDENTIFIER` is a name of your own, like `com.yourname.claude`. Leave `META_APP_ID` and `CLIENT_TOKEN` empty. On a free Apple account, also delete the entitlements block.
- [ ] Make the Xcode project:

  ```bash
  brew install xcodegen
  ```

  ```bash
  cd ~/claude-glasses/ios/ClaudeGlasses && xcodegen && open ClaudeGlasses.xcodeproj
  ```

- [ ] Plug in the iPhone and tap **Trust**. Pick it at the top of Xcode and press **Run**. The first time, the phone asks for Developer Mode: **Settings → Privacy & Security → Developer Mode**, restart it, then press Run again.
- [ ] If the phone says "Untrusted Developer": **Settings → General → VPN & Device Management**, tap the name, then **Trust**.

## 4. Turn on Claude

On the iPhone.

- [ ] Add credit at [platform.claude.com/settings/billing](https://platform.claude.com/settings/billing) ($20 is plenty to start), then make a key at [platform.claude.com/settings/keys](https://platform.claude.com/settings/keys). This is billed separately from your Claude plan.
- [ ] Open the app and paste the key. It's saved only on this iPhone. Don't text it, email it, or paste it into a chat.
- [ ] Put the glasses on and tap **Connect glasses**. Approve it in the Meta AI app, then come back.
- [ ] Say yes to the microphone and notifications.
- [ ] Set a limit in **Settings → Spending → Most a day can cost**. $5 is a sensible start.
- [ ] Want photos? Turn on **Settings → Privacy → Look**. It takes one photo, only when you ask.
- [ ] Leave the app open in the background. Swiping it closed turns Claude off.

Try *"Claude, what can I say?"*, *"Claude, what's the weather today?"* and *"Claude, go quiet."*

## 5. Connect your Mac

Chat can then use your Claude plan instead of the paid key, decks open in the Claude app, and Claude Code is within reach. It works while the Mac is awake.

- [ ] Install [Node.js](https://nodejs.org) 22 or newer, [the Claude app](https://claude.com/download) and [Tailscale](https://tailscale.com/download) on the Mac.
- [ ] Install Tailscale on the iPhone too, signed in to the same account, and leave it on. It's the private link between them.
- [ ] Install Claude Code, close Terminal, open it again, then run `claude` and sign in with your Claude plan:

  ```bash
  curl -fsSL https://claude.ai/install.sh | bash
  ```

- [ ] Get the code, if it isn't on this Mac yet. Keep the folder, because the helper runs from it.

  ```bash
  git clone https://github.com/ckaragitz/claude-for-glasses ~/claude-glasses
  ```

- [ ] Install the helper. It should end with "Claude Code server is running on this Mac". If your projects aren't in `~/code`, put `CODE_ROOTS=~/your-folder` in front of `./deploy`.

  ```bash
  cd ~/claude-glasses/code-server && ./deploy/mac/install.sh
  ```

- [ ] Share it with your iPhone. If it gives you a link to turn on HTTPS, approve it and run this again.

  ```bash
  /Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg 8787
  ```

- [ ] Show the pairing code **in your own Terminal window** and point the iPhone's camera at it. Treat it like a password.

  ```bash
  cd ~/claude-glasses/code-server && npm run pair
  ```

- [ ] Let the Claude app talk to the glasses and use your memory, then quit it and open it again:

  ```bash
  cd ~/claude-glasses/code-server && npm run cowork
  ```

- [ ] In the iPhone app, open **Settings → Memory** and tap **Get it from my Mac**. The Claude app opens with a question. Press Return there if it
  wasn't sent. What Claude remembers about you then shows up on the iPhone, and **Keep all** adds it. No luck? Tap **Ask Claude on this iPhone**
  and paste its answer.
- [ ] To let Claude on your Mac look things up in it, turn on **Use on my computer** there.
- [ ] To keep both the same without doing anything, turn on **Keep in step every day** there. On your Mac, press Return in the Claude app if the
  message wasn't sent, and click **Schedule**. Then open the task "Glasses memory" under **Scheduled** and turn on **Require this computer**:
  without that it can't reach the glasses. Click **Run now** once, and choose **Always allow** if it asks about them. It runs while your Mac is
  awake and the Claude app is open.
- [ ] In the iPhone app, **Settings → My Mac** should show it connected. **Settings → Local or Remote** shows what your Mac does and what needs an API key.

## 6. Link your Claude Code sessions

- [ ] Make every new session one you can talk to from the glasses:

  ```bash
  echo 'alias claude=claude-glasses' >> ~/.zshrc
  ```

- [ ] Open a new Terminal window. Sessions that were already open stay as they are. To link one, quit it and run `claude --continue` in the same folder.
- [ ] Try *"Claude, my sessions"*, then *"Claude, what needs me?"*

**Your project folders need nothing more.** Say *"Claude, in the shop project, fix the checkout bug"*. It goes to the session that's
working there, or starts a new one. Part of the folder's name is enough.

## 7. Add your Projects from the Claude app

Do this once, and your [Projects](https://code.claude.com/docs/en/claude-projects) are on your glasses, with all their threads. Your Mac
passes it on, so it works while the Mac is awake. [What's sent and what's open](code-server/README.md#projects-in-the-claude-app)

- [ ] Open Claude on your iPhone (the app from Part 3) and leave it open. Then run this on the Mac:

  ```bash
  cd ~/claude-glasses/code-server && npm run projects
  ```

  It says so if Tailscale needs your OK first. Your iPhone picks up its own private way to the Mac by itself. If it doesn't within 20 seconds,
  Terminal shows a code: point the iPhone's camera at it, and tap **Connect**.
- [ ] A page opens, [claude.ai/customize/plugins](https://claude.ai/customize/plugins). If there's a **glasses-projects** already, remove it. Choose **Add**, then **Upload plugin**, and pick `glasses-projects.zip` in Downloads. That file is only for you: it holds a key.
- [ ] Turn that plugin off for Claude Code on this Mac, where it has nothing to do:

  ```bash
  claude plugin disable glasses-projects@synced
  ```

- [ ] Let your Projects reach the Mac. In the Claude app, open a Project's settings, then **Environment**. Under **Cloud environment**, add one, leave its **Network access** as it is (**Limited**, with package managers allowed), and put the address that Terminal shows under **Allowed domains**. Pick the same environment in every Project you want on your glasses.
- [ ] Start a new thread in that Project. Terminal says when it has reported, and it shows up on the iPhone under **Projects**. Threads that already run don't. Then try *"Claude, my projects"*.

**Threads that should work on your Mac:** update Claude Code with `claude update` (2.1.321 or newer). In a new Terminal window, start the link in
the project's folder and leave it open. In the Claude app, choose **Work locally** from the Project's **+** menu, and pick that folder.

```bash
cd ~/code/your-project && claude-glasses projects
```

If it says the folder isn't trusted, run `claude` there once, read what it asks, and accept if you trust it. Then try again.

**What stays in the Claude app:** making a new Project, and its settings.

## If something goes wrong

| | |
| --- | --- |
| **Glasses won't connect** | Check Developer Mode is still on in the Meta AI app and the glasses are on your face. Then in this app: **Settings → Try to connect again**. |
| **"You can't connect this app to these glasses"** | Meta says this until you've signed up as a developer (Part 2) and turned on Developer Mode in the Meta AI app. |
| **It stays on "Connecting"** | Tap that line in the app. It drops the attempt and starts a new one. |
| **It says "Closed on your glasses"** | You left Claude on the glasses, so it stays out of the way of your other apps, also when the iPhone app restarts (for up to 8 hours). Say *"Hey Meta, open the Claude app"* or *"Hey Siri, open Claude on my glasses"*, or tap the line. An iPhone app has no icon in the glasses' own list. |
| **Claude thinks you're in another city** | Say *"Claude, I'm in …"*, or set your city in **Settings → About you**. |
| **Developer Mode won't turn on** | The Meta AI app must be signed in to the account you connected in Part 2. Check that verification went through. |
| **Verification is stuck** | Do Parts 3 and 4 except Connect glasses. The app works on the phone, and **Settings → Try it without glasses** shows you the display. |
| **"Hey Meta, open the Claude app" does nothing** | In the Meta AI app, turn on **Launch with "Hey Meta"** for Claude under **App connections**. Meta still calls this experimental. *"Hey Siri, open Claude on my glasses"* does the same. |
| **The action button or the capture button do nothing** | Meta approves those separately. Use *"Claude, …"* and the buttons in the display. |
| **The app stopped opening after a week** | That's the free Apple account. Plug in the iPhone and press Run in Xcode again. |
| **The Mac isn't found** | Wake it, and check Tailscale is on for both. If it stopped working when you set up your Projects, run `npm run projects` on the Mac again with the app open. The log is `~/Library/Logs/claude-code-server.log`. |
| **`claude-glasses` isn't found** | Open a new Terminal window. Still missing? `echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc`, then open another. |
| **A Project isn't on the iPhone** | **Settings → Projects → Cloud threads** shows which step is missing. Then start a new thread: one that was already running may not have the plugin yet. |
| **A thread on your Mac isn't on the board** | Check the `claude-glasses projects` window is still open, and that the thread is working in that folder. |
| **Claude Code on the Mac says a hook isn't connected** | That's the plugin from Part 7. Turn it off on the Mac with `claude plugin disable glasses-projects@synced`. |

## Update later

```bash
cd ~/claude-glasses && git pull && cd code-server && ./deploy/mac/install.sh
```

Then restart any `claude-glasses projects` windows. If the iPhone app changed too, make the Xcode project and press Run again (Part 3).

Full guides: [iPhone and glasses](ios/README.md) · [Mac helper](code-server/README.md)
