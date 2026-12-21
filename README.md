# Claude for Glasses

Claude on Meta Ray-Ban Display glasses. You can:
- Ask anything out loud and watch Claude think, search the web and answer.
- Start Claude agents that keep working in the cloud.
- Approve an agent's risky steps from the glasses.

![Simulated through-the-lens view](docs/simulation/sheet.png)

*Simulated at the display's 600×600 resolution, composited the way an
additive display looks through the lens (black is see-through).*

## Pieces

| Folder | What it is |
| --- | --- |
| `glasses-app/` | The app that runs on the glasses: a Meta Web App built with the Wearables UI Toolkit. It has no secrets in it. |
| `relay/` | A small server that holds the Claude API key. It streams Claude's work to the glasses as display-sized events, using the Messages API for chat and Managed Agents for agents. |

```
glasses ──HTTPS──▶ relay ──▶ Claude API (Messages + Managed Agents)
```

## Try it now, in demo mode (no API key)

```bash
cd relay && npm install && CLAUDE_GLASSES_MOCK=1 npm run dev
```

```bash
cd glasses-app && npm install && npm run dev
```

Open the Vite URL at 600×600. Arrow keys work as the D-pad and Enter works as
a pinch. To render every screen:

```bash
cd glasses-app && npm run build && npm run simulate
```

## Go live

1. Give the relay a key: `ant auth login` on the machine that runs it, or set
   `ANTHROPIC_API_KEY`. See `relay/.env.example` for every setting.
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

## Tests

```bash
cd relay && npm test
```

This tests the mock flows, plus the live Messages and Managed Agents mapping
against a fake Claude API.

Brand assets and their sources are listed in
`glasses-app/src/assets/brand/README.md`.
