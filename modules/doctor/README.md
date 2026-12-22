# Check Ghostdesk, AI commands and saved sessions

Run `gdesk doctor` or `gdesk doctor --json`. The command checks for six executables
on the current search path and asks `gdesk who --json` once. It never starts an AI,
checks account access, opens a window or saves a report. Shell aliases and functions
can work even when an executable is missing.

A matched chat has a saved conversation associated with it. A new chat can take
a few seconds to appear. When two Cursor or OpenCode chats share a folder, Ghostdesk
can leave a session unmatched until it can tell which one is which. Use the chat
number with `gdesk check` to inspect its status.

The JSON report includes `connection`, `commands` keyed by executable, `chats` and
`advice`. Each chat has an `id`, `agent`, `matched` (null if unknown) and `sharedFolder`
(another chat of the same AI reports the same folder). Output omits chat text, names
and paths. Exit status is 0 for a valid app reply, 1 for a connection or reply error,
and 2 for invalid arguments. Missing optional commands and unmatched chats are advisory.

Run the offline checks with `python3 modules/doctor/test.py`.
