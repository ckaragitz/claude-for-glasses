# Claude for Glasses

[README.md](README.md) says what the app does and how it works. [ios/README.md](ios/README.md) and
[code-server/README.md](code-server/README.md) go deeper.

## Changes go through pull requests

- Never push to `main`. One branch and one pull request for each change, from the latest `main`.
- If it needs work that isn't merged yet, base the pull request on that branch and say so in the first line. When that one is merged,
  bring `main` into yours and point it at `main`.
- CI has to be green before a merge. Fix what failed: never skip a test or loosen a check to get there.
- Merge with **Squash and merge**, so `main` gets one commit for each change. The owner decides when.

## Before you push

Run what covers the folders you changed. CI ([ci.yml](.github/workflows/ci.yml)) runs all of it on every pull request.

| Changed | Run |
| --- | --- |
| `code-server/`, `relay/` | `npm run typecheck && npm test` in that folder |
| `glasses-app/` | `npm run build` in that folder |
| `ios/ClaudeKit/` | `swift test` in that folder, after `npm ci` in `relay/` and `code-server/`. Without those, a quarter of the tests skip or fail. |
| `ios/ClaudeGlasses/` | Needs a Mac: `xcodegen`, then build. Without one, CI is the check, so say that you haven't built it. |

CI has no iPhone and no glasses. When a change affects either, say in the pull request what was tried on real ones and what wasn't.

## This repository is public

- No keys, tokens, pairing codes, or names of private projects and people, in files, commit messages or pull requests.
- `ios/ClaudeGlasses/project.yml` is edited on each Mac for its own Apple team and bundle ID. Never commit those edits. CI fails if they
  get in.
- CI needs no secrets. Keep it on `pull_request`, never `pull_request_target`, because anyone can open a pull request here.
