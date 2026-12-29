# Projects on your glasses

A plugin for the threads of your [Projects](https://code.claude.com/docs/en/claude-projects). It tells your own computer, through the
**Glasses** connector, what a thread was asked, what it says, its checklist, and what it needs from you. Your glasses and iPhone show that.

- It uses no tokens. Claude Code's hooks call the connector by themselves.
- It passes on the messages of a Project: yours, the threads' and the orchestrator's. Code and files stay in the thread, with one
  exception: when a thread needs your OK for something, it passes on exactly what that would do, like the command or the change to a file,
  so you never say yes to something you can't see. Your yes or no works from the glasses for almost ten minutes, and in the Claude app
  all the time.
- Claude Code runs it in your other cloud sessions too, the ones that aren't in a Project. From those, your messages and what needs your
  OK also reach your computer. It ignores them and writes nothing down.
- Without the connector, or while your computer is off, it does nothing and Claude carries on.

How to set it up is in [code-server/README.md](../README.md#projects-in-the-claude-app).
