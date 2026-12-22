# Background tools for Brave, Mac apps and Godot

Run `gdesk outside guide` to choose a tool. The [guide](GUIDE.md) explains each command and what it verifies. Run `gdesk outside PART help` for exact arguments.

Each module uses Python 3's standard library and exports `USAGE` and `main(args)`. Exit code 0 means success, 1 means an operation failed, and 2 means the arguments were invalid.

| Part | Requirements |
|---|---|
| brave | Running Brave with existing automation permissions. Page inspection also uses Cua Driver. |
| app | Cua Driver with existing access to a supported native app. |
| godot | Godot 4. Runs headlessly and holds the background job lock for each check, tree or run. |

Run `python3 tests/outside.py` for offline tests. They block real tool launches and network connections. Keep real browser tests under `/tmp/gdesk-outside-heavy.lock`. Godot takes that lock itself.
