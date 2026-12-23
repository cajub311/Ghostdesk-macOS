# Ghostdesk user guide

[Getting started](../README.md) · [Optional tools](tools.md)

| Keys | What happens |
|---|---|
| Drag a window over another and hold still until it glows, then let go | They join into one window. Lined-up title bars join at once. A quick drop just overlaps |
| Hold ⌃⌘ | See every shortcut. Let go and the list is gone. Help → Keyboard Shortcuts keeps it open |
| ⌃⌘A | Ask several AIs the same question. Each gets its own chat, side by side in one new window. Tick the box to give each its own copy of a git project |
| ⌃⌘E | Open the newest page, picture, game or file the chat in front made |
| ⌃⌘F | Find a chat. Try `#7` for an exact open number. Tab and Shift-Tab step through Open, Saved, Last Quit, Pinned and Closed |
| ⌘D in Find | Pin or unpin the selected conversation. Return jumps to an open chat or resumes a saved one |
| ⇧⌘T | Reopen the most recently closed AI chat |
| ⌃⌥G | Show or hide every chat, from any app |
| ⌃⌘O | Peek at every chat and its last few lines, click one to jump |
| ⌃⌘P | Back to the previous chat |
| ⌃⌘Z | Undo the last join |
| ⌃⌘S | Send the selected text to another chat (you see it first) |
| Chat → Do This Next… | Leave a job for a busy chat. It is sent when that chat finishes well |
| Chat → Carry On With Another AI… | Hand this chat's job to another AI, which opens beside it. You see the handover first |
| Chat → Copy Last AI Reply | Copy the last completed reply from the current chat without its progress display |
| ⌘Y | Jump to the next chat that needs you, then to ones that finished while you were not looking (marked “new”). If there are none, open Find |
| Show → Search Open Chats | Search recent text in open AI chats. Choose it again to refresh |
| Show → Recap | See tasks and files, including files edited by more than one chat |
| ⌃⌘J | Join all windows |
| ⌃⌘U | Split this chat off into its own window |
| ⌃⌘K | Draw with the AIs. Press Q on the canvas for checklists, flowcharts, tables and notes |
| ⌃⌘B | Open the browser belonging to the focused chat |
| ⌃⌘M | Show or hide drawing tools and marks on the current browser page |
| Show → Skills | Search local guides, filter to Guide Library or browse Toolbox. Choose Use in chat to prepare a request |
| Show → Connections | See Guide Library service health, available commands and connector settings |
| ⌃⌘G | Live code changes. Click a changed line to add a note. Open Notes to review, copy or send them to a chat |
| ⌃⌘T | Spread out all open windows on this screen in an even grid |

Any AI with a shell can use `gdesk`. From a fresh checkout, run `./gdesk help` in the project folder.
To call it from anywhere, add that folder to your shell’s search path. The command finds its add-ons beside it.

```
gdesk me                        my chat number, with --json for details
gdesk who                       every AI chat, what it is doing and its files
gdesk doctor                    check the app, installed AI commands and session matches
gdesk tell blue "I'm done"      message another chat
gdesk next 3 "add the sound"    hold a job until chat 3 finishes. gdesk next 3 lists them, --drop N removes one
gdesk carry 3 codex             hand chat 3's job to another AI, in the same folder. Add --show to only see the handover
gdesk made game.html            say what you made, so ⌃⌘E opens it. Without a path it lists the last 10
gdesk keys                      every shortcut in the menus
gdesk about                     which build is running, and if a newer one is installed
gdesk page errors               what broke on the page in your browser since it loaded
gdesk new claude,codex "question"    ask both, side by side in one window. The question can be long
gdesk new claude,codex "fix the menu" --copy menu    the same, but each changes its own copy. If one can't be made, none are
gdesk wait 3,4,5 900            wait up to 900 seconds for all of them. Add --any to stop at the first
gdesk copies                    copies of a project with work the lead branch lacks, and which version is tested, installed and running
gdesk spread                    put all open windows on this screen in an even grid
gdesk recap                     tasks and recent edits shared across chats
gdesk limits                    how much of each AI is used up (needs the ghostdesk-limits command)
gdesk recap --attention         questions, failed turns and interruptions
gdesk recap --away              what happened while you were away: questions first, then finished answers
gdesk files --shared            recently edited paths reported by more than one chat
gdesk watch 3 8                 first change to status, task or files in either chat
gdesk replies 3 8 --json        collect completed answers in order and report other states
gdesk search "menu fix" --context 2    matches with two lines on either side
gdesk search --past "menu fix"  the words in saved conversations from the last 30 days
gdesk history "menu fix"        saved conversations by title, request or folder
gdesk history --last            saved conversations open when you last quit
gdesk pin 3                     keep this conversation in Pinned. Also accepts a saved ID
gdesk history --pinned          find your pins. Use gdesk unpin ID to remove one
gdesk history --closed          recently closed chats, newest first
gdesk reopen                    resume the last AI conversation you closed
gdesk resume ID --show          preview the command without opening anything
gdesk resume ID                 open a saved conversation or return its open chat number
gdesk resume --last             reopen every chat from the last quit. Add --show to only list them
gdesk panel skills              open the picker beside your chat
gdesk skills browser            search local and bundled guides
gdesk skills suggest "build a Godot game"   rank guides for a job
gdesk skills tools video        search an optional local tool catalog
gdesk skills read gdesk         print a guide without running it
gdesk skills show gdesk         read it in the panel
gdesk skills use ghostdesk:gdesk "Check status"   draft a request for any chat
gdesk connections check --panel  check Guide Library and verify GitHub access
gdesk connections github --panel  see this project's open issues, PRs and workflow runs
gdesk connections watch --panel   follow local service changes for five minutes
gdesk page wait "Results"       wait up to 10 seconds for text in your Ghostdesk browser
gdesk outside guide             Brave, Mac apps and Godot in the background
gdesk help                      the rest
```

**Use a local guide.** In **Show → Skills**, search for a guide, then press Return or click **Use in chat**.
Describe the job, copy the request and paste it into the AI chat you choose. The request tells that AI how to read
the exact guide. For direct delivery, the [Skills add-on](../modules/skills/README.md) also supports `--to` and `--new`.
The Toolbox tab reads Guide Library’s last inventory and shows its date. Each AI still uses its own tools and permissions.

**Check a connection.** [Connections](../modules/connections/README.md) works locally by default.
For GitHub, run `gdesk connections github OWNER/REPO --panel` with the existing GitHub CLI login.
Pick **Use in chat** beside a pull request, issue or Actions run to prepare a request with its link.

**Working with several AIs.** Use `gdesk files menu.swift` before changing a file. It checks up to four recent
paths per open chat. A missing entry can mean the AI hasn't logged the edit yet. Use exact chat numbers
for actions such as sending messages. The command also accepts a full name, color or AI when unambiguous.
Task text alone can never select the recipient.

Run `gdesk watch 3 8 --until done --until "needs you"` to get the first matching update. Then
`gdesk replies 3 8` shows the completed answers and the state of each other chat. It accepts up to 24
distinct numbers. A failed or missing chat gets its own row. Nothing is forwarded to another chat.
An AI can't answer a question in a chat it did not open, or press keys in or close one that is busy or asking. It may add
`--asked` only if you told it to. If a question comes up while a message is going in, Ghostdesk types the message but does not
press Return, so the message can't answer it. If you have typed something in a chat and not sent it, messages from other chats
wait until you send or clear it.
The [watch](../modules/watch/README.md), [file lookup](../modules/files/README.md) and
[diagnostic](../modules/doctor/README.md) commands also support `--json`.

When a chat you are not looking at needs you or fails, a Mac notification says so and shows its question. Click it to go
there. You also get one when a chat worked for 10 minutes or more and finished while you were in another app. Chats that an
AI opened leave that to the AI.

The title says how long a chat has been working or done, such as “done 4m”. A chat that hit its usage limit says **paused**
and until when, if its log says so. `gdesk wait` keeps waiting for it.

**If a chat looks stuck**, run `gdesk check 3` with its number from `gdesk who`. Cursor can be waiting for
confirmation, even if the question has scrolled away. OpenCode shows failed and interrupted turns separately.
`gdesk wait` exits with an error for either result. If Ghostdesk can't match a log, use `gdesk read 3` for the screen.
When several chats share a folder, Ghostdesk uses Cursor’s open session database and OpenCode’s session ID or launch prompt
to distinguish them. Ambiguous matches can leave the task and reply blank.

**Choose Keep running at quit to leave chats active.** Open Ghostdesk again and the windows are back where they were, with their text,
dividers, tabs, browsers, code views and “new” marks. A chat that finished meanwhile is marked “new” too. A browser opens the
same page, but signed out. Zoomed, minimized and full-screen windows come back as normal ones. Add-on panels and terminals
with nothing running do not come back.

Closing a chat (⌘W) ends it. Ghostdesk asks first if something is still running in it. A restart of the Mac or a power cut
ends them all. Then **Find → Last Quit** offers the conversations, and **Reopen All** resumes every one. Ghostdesk keeps the session IDs on this Mac. It reads the history that Claude, Codex, Grok,
Antigravity, Cursor and OpenCode already save. A missing folder or a chat without a readable history can prevent reopening.

**When a newer Ghostdesk is installed**, the Ghostdesk menu shows **Newer Version Ready: Restart Ghostdesk…**. If a restart would
end chats, it says how many and asks first.

**Only one Ghostdesk can use a folder** (normally ~/Library/Application Support/Ghostdesk). A second one closes itself and
brings the first one forward.

A ⚠ in a title bar means two open chats lately changed the same file. Inline images are turned off, because this terminal
engine lacks Ghostty's security fixes for them.

**Each chat keeps its own browser** when you use `gdesk browse` or `gdesk page`, even after windows join.
The shortcut ⌃⌘B uses the same browser. Sign-ins and site data stay in that pane until it closes or you quit.
Open a browser or canvas beside your chat to watch an AI work. Drag the divider to resize it.
Press ⌃⌘M in the browser or its chat, then circle a headline, draw an arrow or use the pen.
Drag the toolbar by its handle. Browse lets clicks through. The × and ⌃⌘M hide the tools and keep
your marks until you leave the page. **Send mark…** lets you choose a chat for the latest mark,
a cropped picture and the matching page text. A page cannot send a mark on its own.
Try [the editable lake adventure](../examples/lake-adventure.html) or use the
[optional Brave and Chrome extension](../extras/browser-markup/README.md) for local drawing.
To use a specific browser or panel, include its number with `gdesk page text --in 7`.
For dynamic pages, `gdesk page wait "Results" --in 7 --timeout 20` checks the first 30,000 characters of body
text. Matching ignores case and extra whitespace.

**Start on the canvas.** Press ⌃⌘K and choose an example. On an existing board, click **+ Add** or press **Q**.
Type steps with arrows between them for a flowchart, or paste spreadsheet cells into Table.
Use ⌘Return to add the drawing. You can still draw freehand anywhere on the board.

**Keep a shared checklist.** Tick a box to update the progress bar. Choose Move, click the list and
choose **Edit list** to change its text. Undo works on each tick or edit. An AI can also draw the list.

```sh
gdesk draw - --id release-plan --shot <<'END'
# Release plan
- [x] Sketch the new window
- [ ] Try it with two chats
- [ ] Check the small screen layout
END
```

Use `gdesk canvas read` to see the current checks. Redrawing the same ID preserves manual
checks and unchecks for tasks with the same text, even when the order changes.

**Drawing takes one command.** `gdesk draw 'Ask -> Check: ok' --shot` makes a flow chart and prints a close-up picture of it.
`gdesk draw -` takes piped SVG, HTML, a Markdown table or plain words. `--id NAME` lets a later draw change it in place.
Arrows with `from` and `to` follow what they join. Errors in an HTML drawing are reported to the AI that drew it.
Canvas drawings are shared. For example, `gdesk draw '{"type":"pen","points":[[0,0],[30,60],[60,0],[0,0]],"fill":"teal"}'`
draws a filled stroke.

**Mark up a drawing.** Press **N** in Canvas and click to place numbered pins. Press **H**
and drag across a line to highlight it. Both tools are also in the browser's drawing bar.
In a narrow browser, use the tool picker. **Undo** restores a cleared set of marks.
In Canvas, choose **Move** and select an item. Double-click a note or shape to edit its text.
**⌘D** duplicates the selection. Arrow keys move it a
little, or hold Shift for a bigger step. **Send** shares the canvas picture and a short
hint about your visible selection so the AI knows which part to look at.

**Compare earlier steps.** After two drawing steps in the same Canvas window, choose **Compare** beside **Fit**.
Slide back or use the arrow keys. **Overlay** shows the earlier drawing over the one you started reviewing.
Drag a circle around a detail and choose **Send step** to share the picture, step number and circle locations
with the selected chat. **Undo** here removes a circle. **Live** or Escape leaves the review and discards
its circles. A dot beside Live means the drawing changed while you were looking.

Each open view keeps up to 40 recent steps in memory, fewer for large images. Closing or reloading it
clears that history. Embedded pages appear as placeholders in earlier steps.

**Pins and recently closed chats.** A pin stores just the saved conversation ID on this Mac and survives a restart.
A plain terminal or an AI with no matched log has no ID to pin. The last 20 closed conversations are kept in memory
for this run. Select one in **Find → Closed** or press ⇧⌘T to step back one conversation. The command line equivalent is `gdesk reopen`.
The command line leaves your focus alone.

**Your own name for a chat** (`gdesk name 3 Maps`) belongs to the conversation. It comes back when you reopen it, and Find
can search for it. Open chats in Find are sorted: those that need you, then failed ones, new ones, finished ones and working ones.

Search Open Chats reads recent scrollback here and typically the latest reply in other apps. Its snapshot and your code review
notes live in memory until the pane closes. Review notes include file names and line numbers as they were when you wrote them.
Choose **Send notes** to send the comments without the source excerpts. See [Search](../modules/search/README.md) for limits.
