# Projects on your glasses

A plugin for the threads of your [Projects](https://code.claude.com/docs/en/claude-projects). It tells your own computer what a thread was
asked, what it says, its checklist, and what it needs from you. Your glasses and iPhone show that.

- It uses no tokens. Claude Code's hooks send the reports by themselves.
- It passes on the messages of a Project: yours, the threads' and the orchestrator's. Code and files stay in the thread, with one
  exception: when a thread needs your OK for something, it passes on exactly what that would do, like the command or the change to a file,
  so you never say yes to something you can't see. Your yes or no works from the glasses for almost ten minutes, and in the Claude app
  all the time.
- Claude Code runs it in your other cloud sessions too, the ones that aren't in a Project. From those, your messages and what needs your
  OK also reach your computer. It ignores them and writes nothing down.
- Each report is what Claude Code gives a hook, so it also holds the last message of a turn, which your computer doesn't use or keep. The
  name of the thread's folder comes along too, and the project is called after it until its real name is known.
- While your computer is off, or can't be reached, it does nothing and Claude carries on.

It doesn't work as it is here, because it doesn't know your address. `npm run projects` makes your own copy with the address and its key
in it. Two small scripts in the thread's container do the work: `send.sh` passes on what Claude Code tells a hook, and `place.sh` adds what
it leaves out. Claude Code on your computer gets the plugin too, and there both do nothing.

How to set it up is in [code-server/README.md](../README.md#projects-in-the-claude-app).
