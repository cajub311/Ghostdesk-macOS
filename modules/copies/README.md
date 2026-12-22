# Which copies of a project made it into the lead branch, and which still have work in them

| Command | What you get |
|---|---|
| `gdesk copies` | Every copy (git worktree) of the project in this folder, compared with what the main checkout is on |
| `gdesk copies ~/Projects/demo --into main` | The same for another project and lead branch |
| `gdesk copies --json` | All of it for another tool |
| `gdesk panel copies` | A page, always compared with what the main checkout is on. From the Show menu, which has no folder, it shows Ghostdesk itself |

The first line names the exact branch and commit everything was compared with. Copies with work left come first.

- **Commits** not in the lead branch. "Maybe already in" means the lead has a commit with the same changes under another
  number, such as a cherry-pick. Only the changes are compared, so check before you throw one away. Merge commits never match.
- **Local edits** are changed and new files nobody committed. A copy whose branch is merged can still have some.
- **Tested** means `./check.sh` passed in full on exactly this commit, with nothing uncommitted. It names the copy if it ran in another one.
- **Installed** and **Running** are the commit and local edits that `build.sh` wrote into the app. The open app answers for itself,
  because it can be older than the installed file. They only show for the project the app was built from.

Tested, installed and running are separate facts. Without proof each one says unknown. That includes any app built before
this add-on existed.

It never changes a project: no fetch, and git's own index is left alone. A copy whose folder is missing or broken is listed as such.
`--json` returns `lead`, `installed`, `running`, `copies` and `branches` (those with no folder and commits not in the lead).

Run `python3 modules/copies/test.py` to test with made-up projects.
