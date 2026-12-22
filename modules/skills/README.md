# Guide Library skills and tools

Open **Show → Skills** or run `gdesk panel skills`. Choose **Guide Library** to see the shared guides.
Search by name or topic. Press Return for the first result, or choose **Use in chat** on a row.
Describe the task and click **Copy request**. Paste into the AI chat you want. If WebKit asks for a
keyboard shortcut, the text is already selected for ⌘C.

## Find and read

| Command | Result |
|---|---|
| `gdesk skills browser` | Search local names, descriptions, clients and plugin sources |
| `gdesk skills --hub browser` | Search only the shared guides |
| `gdesk skills suggest "test a browser form"` | Rank up to six guides by words in their names and descriptions |
| `gdesk skills read NAME` | Print the full guide |
| `gdesk skills show NAME` | Open the guide in the Skills panel, up to 64,000 characters |
| `gdesk skills path NAME` | Find the original file and adjacent references |
| `gdesk skills tools video` | Search the local Guide Library catalog for apps, commands and tools |

Add `--json` to list, suggest or tools queries for structured results. **Toolbox** shows the date of Guide Library’s last
inventory. Use `gdesk skills tools ID` to check an entry. An inventory entry can be out of date. The picker reads
`~/.ghostdesk/knowledge/discovery/catalog.json` without refreshing it or running its commands. It skips entries
marked broken or disabled. Without that file, local skill browsing still works.

## Give a skill to an AI

- `gdesk skills use hub:example "Review this page"` prints a draft. Replace `hub:example` with a guide in the list.
- Add `--to 7` to send that task to an open AI chat by its exact number, using the ordinary `gdesk tell` checks.
- Add `--new codex` to start a new chat with the task. Run `gdesk skills use --help` for launcher names.

Both delivery options need a task. They pass the request and an exact guide reference. The receiving AI
can read it with `gdesk skills read SOURCE:NAME`. Each AI still needs its own tools and permissions.
Guide text stays out of the message.

## How it connects

The add-on looks for `~/.ghostdesk/skills/NAME/SKILL.md` and standalone Markdown guides each time it opens.
New shared guides appear on the next refresh. A link to the same file counts once. Guide Library wins a name collision.
Personal guides take priority over bundled guides and plugin copies. Use `cursor:NAME` or `ghostdesk:gdesk`
for a specific source. The bundled Ghostdesk and upgrade guides are available on fresh checkouts.

Search for `cache` to see plugin guides from Codex, Claude and Cursor. Each guide uses the most recently cached copy
from that source. A cached guide can refer to a plugin that's no longer installed.

The panel receives its list in memory. Only `show NAME` requests a guide body. The panel displays Markdown as
plain text and has no command bridge. No sign-in, installer, background service or Ghostdesk rebuild is required.
