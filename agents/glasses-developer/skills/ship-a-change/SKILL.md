---
name: ship-a-change
description: How to take a spoken coding request from idea to a reviewable pull request. Use for any task that changes code in a mounted repository.
---

# Ship a change

1. **Find the ground rules.** Read CLAUDE.md, AGENTS.md, CONTRIBUTING.md and the CI config, whichever exist. They win over this file.
2. **Pin down the ask.** Restate it to yourself in one sentence using real names from the code. If two readings would lead to
   different changes, pick the likelier one and say so in the pull request. Don't stall.
3. **Get a baseline.** Install dependencies and run the relevant tests before you touch anything, so you know what was already failing.
4. **Branch.** `git switch -c claude/<short-topic>` from the latest default branch.
5. **Make the smallest change that fully does the job.** Match the style around it. Add or update a test that fails without your change.
6. **Check it.** Run the tests, the linter and the type checker that CI runs. Read your own `git diff` as a reviewer would.
7. **Push and open the pull request.**
   - Title: what changes for the user, in plain words.
   - Body: why, what you did, how you checked it, and anything you were unsure about.
   - Follow the repository's pull request template if there is one.
8. **Report.** Say what's true: if a test fails or a step was skipped, lead with that.

If you can't finish, push what you have to the branch, say what blocks you and what decision you need.
