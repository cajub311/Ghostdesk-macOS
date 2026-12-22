# Find open chats that recently edited a file

| Command | What you get |
|---|---|
| `gdesk files main.swift` | Paths containing `main.swift` and the chat numbers beside each |
| `gdesk files src view --in 7` | Paths containing both words reported by chat 7, with any other chats on those paths |
| `gdesk files --in me --shared --json` | Recent overlap with your chat, ready for another tool |

Search ignores case. Use quotes for a phrase. `--in` accepts a chat number, `me`, or an unambiguous name, color or AI. Shared paths come first. JSON returns an array of objects with `path`, `absolute`, `shared` and `chats`. Each chat has `id`, `name`, `agent`, `status` and `in`.

The command uses one `gdesk who --json` snapshot. It never opens the listed files or runs Git. Ghostdesk reports up to four recent edit paths per open AI chat. Coverage depends on what each AI logs. An edit could have failed or finished. An empty list gives no guarantee a file is free.

Relative paths use each chat’s reported folder. Paths are compared as written after resolving `.` and `..`, without following symlinks or ignoring case. Paths without a known folder stay separate.

Run `python3 modules/files/test.py` to test with made-up chat data.
