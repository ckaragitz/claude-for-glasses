---
name: setup-glasses
description: Walk the user through setting up Claude for Glasses on this Mac and iPhone, or adding a Claude Project to their glasses. Use when they ask to install, set up, connect, pair, update or troubleshoot the glasses, the Mac helper or Projects.
---

Take the user through [INSTALL.md](../../../INSTALL.md) one step at a time. Read it first: it's the source for every step and command.

1. Ask which parts are already done, and whether they're here for one thing only ("just Projects" is Part 7). Then check what you can
   yourself before asking: `sw_vers`, `node -v`, `claude --version`, `command -v claude-glasses`, `ls /Applications | grep -i -e tailscale -e xcode`,
   `curl -fsS http://127.0.0.1:8787/v1/health`. Skip what's done.
2. Give one step, wait for it to work, then go on. Say in a few plain words what each command does before you run it. They may not be a programmer.
3. You can run the Mac commands, with their OK. Phone, glasses, Meta, Apple and sign-in steps are theirs: tell them exactly where to tap, and wait.
4. When something fails, read the error, use the table at the end of INSTALL.md and the log it names, and fix it before moving on.

Keep these out of the conversation:

- **API keys, passwords and ID photos.** The Claude API key goes from the browser straight into the iPhone app.
- **The pairing code.** `npm run pair` prints a code that works like a password, so have them run it in a separate Terminal window. Don't run it
  yourself, and don't open `~/.claude-code-server.env`, `~/.claude-glasses-reports-key` or `~/.claude-glasses-projects.json`.

- **The Projects plugin.** `npm run projects` puts `glasses-projects.zip` in Downloads, with a key in it. Don't open it, and have them run
  that in a separate Terminal window too. It opens an address on the internet: say so, and what it takes in, before they do. The iPhone app has to be open while it runs. Then check with
  `tailscale funnel status` that only port 443 is public, and that it leads to 8788, not 8787.

Also have them run in their own Terminal window: `claude-glasses projects` (it has to stay open) and anything that asks for their password.

Before you touch files they have: if `~/claude-glasses` exists but isn't a git clone, ask before replacing it. Check `~/.zshrc` for the alias before
adding it again. Don't accept a folder's trust prompt for them.

Finish by having them say "Claude, my sessions", and list anything still to do.
