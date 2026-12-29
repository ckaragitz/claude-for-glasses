# Projects on your glasses

A plugin for the threads of your [Projects](https://code.claude.com/docs/en/claude-projects). It tells your own computer, through the
**Glasses** connector, what a thread was asked, what it says, its checklist, and what it needs from you. Your glasses and iPhone show that.

- It uses no tokens. Claude Code's hooks call the connector by themselves.
- It passes on the messages of a Project: yours, the threads' and the orchestrator's. Code and files stay in the thread.
- When a thread needs your OK for something, it also passes on the command, the file's name or the address, so you can decide. Your yes or
  no works from the glasses for almost ten minutes, and in the Claude app all the time.
- In a chat or session that isn't in a Project, your message reaches your computer too, which ignores it and keeps nothing.
- Without the connector, or while your computer is off, it does nothing and Claude carries on.

How to set it up is in [code-server/README.md](../README.md#projects-in-the-claude-app).
