# Connections

Open **Show → Connections** or run `gdesk panel connections` to see local clients,
Guide Library guides and catalog entries, and the current state of the Mac services Guide Library tracks.
Finding an installed client only confirms the command exists. Plugin and MCP entries
reflect the dated Hub catalog.

## Check a project

Run these from a project directory. Only the GitHub checks go online, through the existing
GitHub CLI login. They use read-only requests to github.com.

```sh
gdesk connections                        # local check
gdesk connections check --panel          # also verify the GitHub login
gdesk connections github                 # use this project's GitHub origin
gdesk connections github cli/cli --panel # choose a repository explicitly
```

The project view lists up to 12 recently updated open issues and pull requests
and the last five Actions runs. A section shows unavailable if access is missing
or its request fails. Pass `--json` instead of `--panel` for scripts.
A terminal `check` exits with status 1 if it cannot verify GitHub access.

Choose **Use in chat** on a row to prepare a request. For GitHub the request uses
the link to the issue, PR or run. Review the text, copy it and paste it into your AI.
The panel never posts a comment or sends a request to another chat.

## Watch while working

```sh
gdesk connections watch --panel
gdesk connections watch --seconds 120 --interval 20 --json
gdesk connections watch --github cli/cli --panel
```

Watch checks locally every 30 seconds for five minutes by default. Use `--online`
to include a GitHub login check on each refresh. To watch a specific project's open
work and Actions runs, use `--github OWNER/REPO`. Choose 1 to 3600 seconds
and a 5 to 300 second interval. The terminal prints the initial state and changes.
The panel refreshes in place. Closing it stops the watcher at its next refresh.
Press Control-C to stop sooner. No job is installed.

Panel reports stay in memory. Like all command output, results printed to the
terminal can remain in its history. Use `gdesk skills tools WORDS` to look up a
tool and `gdesk skills suggest "TASK"` to find a guide for it.
