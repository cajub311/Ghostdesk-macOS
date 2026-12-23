# What every open chat is on, and which files it changed
`gdesk recap` prints it. `gdesk panel recap` shows it as a page. Run it again for fresh news.
"Not saved to git" counts files in the chat's folder, which other chats may have changed too.

`gdesk recap --attention` lists only chats reporting a question, failure or interrupted turn. Each line includes a `gdesk check` command. It skips Git scans.

`gdesk recap --away` and the Recap panel put what happened while you were away first: waiting questions, chats that stopped early, the first two sentences of finished answers, then chats still working. Only chats that finished and are not yet read count as finished. One line at the top says how to open a chat; each chat then shows its name, color and #number. The usual list stays below under All chats.

`gdesk recap --json` returns `at`, `chats` and `shared`. Each chat has a `matched` flag for whether Ghostdesk found its conversation log. A chat marked done without a match may just be idle. Combine with `--attention` to limit both lists to those chats. In that mode `unsaved` is null.

Recap groups files mentioned in more than one chat’s recent edits. It compares paths relative to each chat’s folder. Separate Git worktrees stay separate. This is a heads-up, since the edits may already be finished.
