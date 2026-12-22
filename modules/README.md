# How to add an add-on

An add-on is a folder in here. Add it and it works, with no rebuild. Delete the folder and it is gone.

| File | What it does |
|---|---|
| `README.md` | Required. The first line is its title in `gdesk addons`. |
| `run` | The command `gdesk NAME ...`. Any language. Needs `chmod +x` and a first line such as `#!/usr/bin/env python3`. |
| `panel.html` | A page. Opens with `gdesk panel NAME`, or from the Show menu after the app restarts. |
| `connection.json` | Optional. Show an installed command in [Connections](connections/README.md). |

Have `run`, `panel.html` or both. Don't use the name of a built-in command (`gdesk help` lists them).

If your add-on uses a local command, put `{"cli":"example","label":"Example"}` in `connection.json`.
Connections looks for the executable on the search path. It never runs the command.
Keep account information, paths and arguments out of this file.

**Getting data into a panel.** Each time the panel opens, `run --data` is run first (30 seconds at most) and must print JSON.
The page then loads it:

```html
<script src="data.js"></script>
<script>if (window.DATA) { /* use it */ } else { /* show window.ERROR */ }</script>
```

For sensitive data, put a file named `memory-only` beside the panel. Ghostdesk runs `run --data --memory-only` and calls
`window.loadPanel(data, error)` inside the local page instead of writing the result to `data.js`. See [Search](search/README.md).

The page is a copy in its own folder and can read only that folder. It has no way to call the app, so do the work in `run`.
Put text from chats in with `textContent`, never `innerHTML`.

**Talking to the app from `run`.** Use `gdesk`, two folders up from your `run`. `gdesk who --json` lists every chat.

**If an add-on breaks,** it runs in its own process, so the app and the other add-ons carry on.

`recap` is a small example with both parts. Run `./check.sh` when you are done.
