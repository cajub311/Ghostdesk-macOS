# Find words in open AI chats, or in saved conversations

Choose **Show → Search Open Chats** or run `gdesk panel search`. Type a word or phrase, then pick a chat to narrow the results. Open Search again to refresh the text and keep your query.

| Command | Result |
|---|---|
| `gdesk search "menu fix"` | Up to three matching lines per chat |
| `gdesk search --in 3 --limit 8 button` | Up to eight lines from chat 3 |
| `gdesk search --in 3 --context 2 --limit 1 "build failed"` | One match with up to two lines before and after it |
| `gdesk search --json "menu fix"` | Matching snippets and a list of chats with limited results |
| `gdesk search --past "menu fix"` | Saved conversations from the last 30 days, newest first |
| `gdesk search --past --ai claude --days 7 --limit 5 "menu fix"` | The same search, limited to one AI, a day range and a hit count |

Use `--limit 1` through `--limit 20` to set the number of matches per chat. Add `--context 1` through `--context 5` to see nearby lines in reading order. A `>` marks the match. With `--json`, each chat gains a `context` array in the same order as `lines`. Each entry has `before` and `after` arrays. Both are empty for matches found only in the chat summary.

Search ignores case, extra spaces and repeated lines. It checks the name, title, task and recent text available from `gdesk read --all`. Ghostdesk provides terminal scrollback. Other apps usually provide just the latest reply. A chat marked **summary only** had no readable reply. Closed chats and plain shells are skipped.

Search keeps at most 240,000 recent characters per chat, sharing a budget of 1.5 million characters. It skips some common credential lines. Treat results as private. The panel keeps the snapshot in memory and saves no chat index or transcript.

`--past` reads Claude, Codex, Grok, Cursor, Antigravity and OpenCode logs on this Mac. It looks only at what you wrote and what the AI answered. Each hit shows the date, AI, folder, first request, up to three matching lines and `gdesk resume ID`. For `--past`, `--limit` is how many conversations to show (default 20). It stops after 20 seconds and says what was not searched. The Search panel still covers open chats only.

Run `python3 modules/search/test.py` to check the command against made-up chats.
