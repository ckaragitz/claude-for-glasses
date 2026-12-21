# Claude for Glasses: iPhone app

A native iPhone companion that puts Claude on Meta Ray-Ban Display glasses with
Meta's Wearables Device Access Toolkit (DAT 1.2.0). The phone talks to the Claude
API directly with your own key. No server is needed.

| Folder | What it is |
| --- | --- |
| `ClaudeKit/` | Swift package: Claude Messages streaming (thinking, web search, fallbacks, photos), Managed Agents (approvals, auto mode, session deletion), demo mode and the Markdown layout used on the glasses. Pure Foundation and tested. |
| `ClaudeGlasses/` | The app: glasses screens (Display DSL), the DAT connection (display, speech, inputs, camera, "Hey Meta" launch) and the SwiftUI phone app. |
| `GlassesSim/` | Renders the app's real glasses screens to PNGs on any machine, for design review. |

## What it does

- **Ask**: say "Hey Meta, open Claude", or pinch Ask, then just talk. The display
  shows Claude's live thinking summary, web searches and the answer. Long answers
  are paged, the key fact is shown big and code comes in a card.
- **Look** (opt-in): press Look, or the capture button. The glasses take one photo,
  then you ask about it ("what plant is this?"). The photo goes only to Claude.
- **Agents**: give Claude a task ("research the best carry-on bag", "fix the
  failing tests"). It runs in an Anthropic cloud sandbox while you go about your
  day. Risky steps pop up as an Allow / Deny card on the glasses, unless auto
  mode is on.
- **Phone**: a live mirror of the glasses, a composer (type, or ask about a photo
  from your library), agent cards with approvals and follow-ups, and Settings.

## Set up

You need Xcode 26.4+ (Swift 6.3+), an iPhone with the Meta AI app, and the glasses.

1. Register the app in the Meta Wearables Developer Center to get a **Meta app ID**
   and **client token**.
2. Generate the project:

   ```bash
   brew install xcodegen
   ```

   ```bash
   cd ios/ClaudeGlasses && xcodegen
   ```

3. In `project.yml`, or in Xcode's build settings, set `DEVELOPMENT_TEAM`,
   `META_APP_ID` and `CLIENT_TOKEN`. Then open `ClaudeGlasses.xcodeproj` and run
   it on the iPhone.
4. In the app, tap **Connect glasses**. This opens the Meta AI app to approve.
   Then add a Claude API key from console.anthropic.com (Settings → Claude API key).
   Without a key it runs in demo mode.

No glasses yet? Turn on **Settings → Use simulated glasses** to use Meta's
simulated Ray-Ban Display and its display preview.

## Privacy, in detail

| Data | Where it goes |
| --- | --- |
| Questions, answers, Look photos | iPhone → `api.anthropic.com` with your key. Nothing else. |
| API key | iPhone Keychain, this device only (`…AfterFirstUnlockThisDeviceOnly`), never iCloud. |
| Voice | Transcribed by the DAT speech capability. Only the text reaches the app. |
| Camera | Closed unless Look is on *and* you press it. Opened for one photo, then closed. Camera permission is asked only when you turn Look on. |
| DAT analytics / crash reports | Opted out in `Info.plist` (`MWDAT > Analytics > OptOut = YES`). |
| Chat history | In memory only. Resets after 15 quiet minutes or "Start a fresh conversation". |
| Agent sessions | Kept on your Anthropic account until dismissed. Dismissing deletes them by default. |
| Web search | Optional for answers (on) and agents (off). Queries go through Anthropic's search tool. |

Anthropic doesn't train on API inputs or outputs by default under its commercial terms.

The glasses and the Meta AI app are Meta software, and this app can't change what
they do on their own. Review the Meta AI app's privacy settings. If you want Claude
over Meta AI, use "Hey Meta, open Claude" and keep using Claude from there.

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

**Not yet verified on a device:** the app target (the SwiftUI UI and the DAT
calls in `GlassesController.swift`) was written against the DAT 1.2.0 Swift
interfaces but hasn't been compiled in Xcode yet. ClaudeKit and the glasses
screens compile and run on Linux with Swift 6.1.
