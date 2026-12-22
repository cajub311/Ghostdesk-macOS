# Tools

Open **Show → Tools…** from a chat or its browser. Reopen it from a different chat to change the target. Check the chat number and folder at the bottom left. Closing the panel leaves the work in its original windows. Comparisons, excerpts, recordings and drafts live in memory until you quit.

## When several AIs are working

**Battle mode** starts two or three AIs in separate Git worktrees. Each starts from the current commit. Save unfinished work in a commit first if every copy needs it. Pick a favorite to mark it in the comparison. The button leaves all branches and files in place. Click a chat number to visit it. Use `gdesk copies` to review the branches.

**AI council** starts two or three separate chats with a request for advice only. Refresh replies when they finish. Start debate passes the answers to a fresh set of the same AIs. Get verdict gives the debate to the AI you choose. These are real prompts sent to the selected providers. Read the replies before sharing them. A full council of three uses seven chats. You can stop after any round. Only replies that Ghostdesk can match to a finished session qualify.

**Quiet mode** minimizes separate windows where every chat is working. A question, a failure or a completed task restores the window. You can bring them all back early. Tabs, full screen, windows already minimized and windows with other kinds of panes stay as they are.

## One chat at a time

**Explain this** uses highlighted terminal text, a pasted quote or the last saved reply. Review the excerpt, add a question and choose an AI. The new chat gets the excerpt and question. Your original conversation keeps going.

**Try another way** uses the same excerpt and an alternative you describe. It starts a new conversation in its own Git copy of the latest commit. This preserves the current files. You can quote any earlier answer without rolling back the project.

**Do this next** holds five editable tasks per chat. Move them up and down, change one, or remove it. The first waits for your Send click and a finished, matched AI session. Clear any unfinished text in the terminal first. A changed session or a pending question keeps the task on hold.

## Checking a fix

**Record a bug** works on a local file or localhost test page in Ghostdesk. Open Tools, start recording, then click buttons, tabs or disclosure controls in the preview. Stop before leaving the page. Up to 40 clicks are kept, with control labels and selectors. Inputs, links, forms, keyboard events and video are skipped. Describe what went wrong and optionally enter text you expect after replay.

Reset the preview to the same starting state. Replay clicks the real controls again and stops if a target changes. Only use a disposable test page. You can copy the report or open a fix chat with it. After the fix, reload the preview and replay. A match checks for visible text, so choose text that appears only on success.

**Prove it works** reads up to the last 4 MB of the matched Claude or Codex log on demand. It shows recognized test commands and their recorded outcomes from the latest request. Arguments and raw output are omitted. A command can succeed even if a particular case was skipped. Missing evidence stays unknown.

## Developer check

Run `./check.sh tools` in the source folder on macOS. The test app uses an isolated folder, local fixtures and stand-ins. It cannot invoke actual AI launchers through these tools. The recorder uses an isolated WebKit content world and accepts synthetic clicks only in the hidden test app.
