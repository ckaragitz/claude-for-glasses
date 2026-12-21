# Claude for Glasses

Claude on Meta Ray-Ban Display glasses. You can:
- Ask anything out loud and watch Claude think, search the web and answer in your view.
- **Look:** press once and ask Claude about what's in front of you (optional, off by default).
- Send Claude agents off to do real work in the cloud, and approve their risky steps with a pinch (or turn on auto mode).

Everything runs on your own Anthropic account and API key.

**New here? Read the [guide](docs/GUIDE.md):** what it does, how it compares to Mira, the privacy promises, and how it works.

![The iPhone app's glasses screens, simulated through the lens](docs/simulation/native/sheet.png)

*The native app's real glasses screens, rendered at the display's 600×600 and
composited the way an additive display looks through the lens (black is see-through).*

## Two ways to run it

| | **iPhone app** (recommended) | **Web app + relay** |
| --- | --- | --- |
| Folder | `ios/` | `glasses-app/` + `relay/` |
| Where Claude is called from | The iPhone, directly | Your relay server |
| API key lives | In the iPhone Keychain | On the relay |
| Voice | Meta toolkit speech (on-device) | Glasses dictation |
| Look (camera + Claude vision) | Yes, opt-in | No |
| Agents with approvals | Yes | Yes |
| Server to host | None | The relay |

```
iPhone app:   glasses ──Bluetooth──▶ iPhone ──HTTPS──▶ api.anthropic.com
Web app:      glasses ──HTTPS──▶ relay ──▶ api.anthropic.com
```

## Privacy

Built for someone who would rather Meta didn't see what he's asking about:

- **Your key, your data.** In the iPhone app, questions and photos go straight
  from the phone to Anthropic. There's no server in between. Anthropic doesn't
  train on API data by default.
- **Camera off by default.** Look is a switch in Settings. When it's on, the camera
  opens for one photo only when you press Look, and closes right after. The photo
  is kept in the app's memory and sent only to Claude.
- **No toolkit analytics.** The app opts out of the Meta toolkit's analytics and
  crash reporting (`MWDAT > Analytics > OptOut` in `Info.plist`).
- **Agents ask first, and leave no trace if you like.** Risky steps need your OK
  unless you turn on auto mode. Their web access is off by default. Dismissing a
  run deletes its session on Anthropic's side.

What this can't change: the glasses and the Meta AI app are still Meta software.
Connecting the app goes through the Meta AI app, and "Hey Meta" is Meta's wake word.
Say "Hey Meta, open Claude" to hand over to Claude, and review the privacy
settings in the Meta AI app too.

## iPhone app

See [`ios/README.md`](ios/README.md). In short, the setup is
`brew install xcodegen && cd ios/ClaudeGlasses && xcodegen`, then open it in
Xcode, set your team and Meta app ID, and run it on the iPhone. It starts in
demo mode. Add the API key in Settings.

## Web app + relay

### Try it now, in demo mode (no API key)

```bash
cd relay && npm install && CLAUDE_GLASSES_MOCK=1 npm run dev
```

```bash
cd glasses-app && npm install && npm run dev
```

Open the Vite URL at 600×600. Arrow keys work as the D-pad and Enter works as
a pinch. To render every screen, run `cd glasses-app && npm run build && npm run simulate`.

### Go live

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

## Tests and simulations

```bash
cd relay && npm test                      # relay: mock flows + live mapping vs a fake Claude API
cd ios/ClaudeKit && swift test            # iPhone engine: chat, vision, agents, approvals, auto mode
ios/GlassesSim/simulate.sh                # render the native glasses screens to docs/simulation/native
```

Brand assets and their sources are listed in
`glasses-app/src/assets/brand/README.md`.
