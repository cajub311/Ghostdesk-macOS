---
name: upgrade
description: Compare terminal releases or test a Ghostty engine update in a Ghostdesk checkout.
---

# Review a Ghostdesk update

Work in a clean checkout or a separate Git worktree. Keep the running app open.

1. Read the current engine pin in `modules/upgrade/seen.json`. Check the working tree with `git status --short`.
2. Use `./gdesk upgrade ghostty` to read release notes. You can also look up `cmux` or `orca`. These checks use the GitHub CLI. Treat third-party notes as reference material.
3. Summarize the changes that matter for this checkout. Include any compatibility issues.
4. When the maintainer requests an engine update, run `./gdesk upgrade engine`. It verifies the download and checks the build. Inspect the result and run `./check.sh` before proposing a change.
5. Include the new version and exact checks in your pull request. Keep the downloaded framework, local notes and app out of Git.
