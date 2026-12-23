# Carry a chat's job on with another AI

```sh
gdesk carry 3 codex
gdesk carry 3 codex "keep the tests green"
gdesk carry 3 codex --show
gdesk carry 3 cursor-agent --anyway
```

The old chat's requests, answers and files become the first message of a new AI, opened beside it in the same folder. Extra words go after that handover. `--show` only prints the message. A working chat is left alone unless you add `--anyway`.

The handover is at most 24,000 letters. Lines that look like keys are removed first. The new AI is told this is background, not new orders.
