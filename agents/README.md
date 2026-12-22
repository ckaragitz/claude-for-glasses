# The coding agent template

`glasses-developer/` defines the Claude Managed Agent behind Code mode's **Claude coding agent**: its instructions, the full
agent toolset (bash, file editing, search), GitHub's MCP server for pull requests, a skill for shipping a change, and a
cloud environment that can reach the web (`environment.yaml` says how to lock it down).

You have two ways to use it:

- **Do nothing.** Add a GitHub token in the app and it creates a built-in version of this agent for you.
- **Deploy your own** from this folder, change whatever you like, and point the glasses at it. It's versioned with your code, and
  `ant apply` updates it in place.

## Deploy your own

The quickest way is to open this repo in Claude Code and say:

> Deploy the agent in agents/glasses-developer with the ant CLI, then give me the agent, environment and vault IDs.

Or by hand, with the [`ant` CLI](https://platform.claude.com/docs/en/api/sdks/cli) and `jq`. Sign in to the same Claude Console workspace
as the API key in your iPhone app, or the app won't be able to see the agent.

```bash
ant auth login
```

Check the plan, then apply it:

```bash
ant apply --dry-run -v agents/glasses-developer/agent.md agents/glasses-developer/environment.yaml agents/glasses-developer/vault.yaml
```

```bash
ant apply agents/glasses-developer/agent.md agents/glasses-developer/environment.yaml agents/glasses-developer/vault.yaml
```

That writes `claude-lock.json`, which holds the IDs. Next, give the vault a
[fine-grained GitHub token](https://github.com/settings/personal-access-tokens) with **Contents** and **Pull requests** set to
read and write, on only the repos you want it to touch. Paste the token at the silent prompt, so it stays out of your shell history:

```bash
read -rs GITHUB_PAT && export GITHUB_PAT
```

```bash
jq -n '{display_name: "GitHub", auth: {type: "static_bearer", mcp_server_url: "https://api.githubcopilot.com/mcp/", token: env.GITHUB_PAT}}' \
  | ant beta:vaults:credentials create --vault-id "$(jq -r '.resources["./agents/glasses-developer/vault.yaml"].id' claude-lock.json)"
```

In the app, open **Settings → My Claude → Where code runs → Claude coding agent** and choose **glasses-developer** under **Agent**. The app reads your
account's list, so there are no IDs to copy, and it matches the environment and vault with the same name. This agent uses its own
vault for GitHub. To have the repo cloned before it starts, also save a GitHub token and repos in the app: Anthropic's git proxy uses
them to clone and push, and the token never enters the agent's sandbox.

## Connect any other agent

It works the same way for Agents mode. Deploy an agent to your Anthropic account however you like, then in the app open
**Agents → Connect** and tap it. From then on: *"Claude, ask Research to compare the top three."*

Two things make an agent feel at home on the glasses:

- **Questions.** Copy the `ask_wearer` tool from `glasses-developer/agent.md`. Its questions become cards you can answer by voice.
- **Short endings.** Ask it to finish with one to three short sentences, the key fact in **bold**.
