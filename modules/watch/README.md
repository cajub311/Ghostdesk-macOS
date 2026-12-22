# Wait for activity in any of several AI chats

```sh
gdesk watch 3 8 g42
gdesk watch 3 8 --until done --until "needs you" --timeout 300 --json
```

Use numbers from `gdesk who`. By default the first check sets a baseline. The first
later check with a changed status, task or recent file list returns **all** chats
that changed, in argument order. Use `--until` to match a status instead. An
already matching chat returns immediately. Repeat it to accept several states.

One `gdesk who --json` lookup covers all the chats every 3 seconds (`--interval`
1–60). The total time limit is 120 seconds (`--timeout` 1–3600). Short changes
between checks can be missed. A missing AI, failed lookup or timeout exits
with a nonzero code and a message on stderr.

`--json` gives an array such as `[{"id":"8","status":"working","changed":["files"]}]`.
Use `gdesk check 8` for details. Watch keeps snapshots in memory and prints only
IDs, status and changed field names.
