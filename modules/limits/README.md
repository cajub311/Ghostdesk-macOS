Limits: how much of each AI you have used, and which one has the most room

Needs a command called `ghostdesk-limits` that prints one line per AI, like this:

```
Grok: Weekly pool: 4% USED (resets Mon 6:24 PM)  |  5h: 0% USED
```

`gdesk limits` prints the list. `gdesk panel limits`, or Show → Limits, draws it as bars, sorted by the fullest limit of each AI. One full
limit does not always stop an AI, so look at all of its bars.
Ghostdesk itself signs in to nothing and saves nothing but the last page it drew.
