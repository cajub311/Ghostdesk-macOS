# Contribute to Ghostdesk

Small fixes, new add-ons, tests and documentation are welcome. To suggest a feature, describe a task you want to do and how you work around it today.

## Run a local copy

1. Fork the project on GitHub. Clone your fork and open its folder in Terminal.
2. Create a branch with `git switch -c fix/short-description`.
3. Follow the [build instructions](README.md#quick-start). Use `open dist/Ghostdesk.app` to try the app. If Ghostdesk is already running, opening another copy may bring the first one forward. You can run the hidden checks without closing it.
4. Keep the change focused. For an add-on, start with [the module guide](modules/README.md).

## Test the change

Run from the checkout in a macOS desktop session. The suite builds the app and runs hidden copies with temporary folders and test sessions. Use synthetic examples. Keep the live app and its data out of tests.

```sh
./check.sh tools
./check.sh
git diff --check
```

Replace `tools` with `panes`, `teamwork` or `windows` for another focused check. For documentation changes, check links and preview the Markdown. Report any checks you skipped.

## Open a pull request

Stage only the files you intended to edit. Review `git diff --cached` and your Git author email before committing. You can choose a GitHub noreply address. Leave local configuration, build output, chat transcripts, screenshots of private work and credentials out of the commit.

Push your branch to your fork and open a pull request against `main`. Explain the problem, what changed and how you tested it. Use fictional content in examples. A maintainer reviews changes before merging. Contributions use the project's [MIT license](LICENSE).
