<p align="center"><img src="icon/ghost.png" width="120" alt="Ghostdesk ghost wearing headphones"></p>

# Ghostdesk

**A macOS terminal workspace for people who use coding assistants.** Run Claude Code, Codex and regular shells in separate Ghostty-powered windows. Drag two together to compare their work. Open a browser beside the code, circle a bug and send the marked-up page to the chat working on it.

[Quick start](#quick-start) · [Shortcuts and commands](docs/guide.md) · [Eight optional tools](docs/tools.md) · [Contribute](CONTRIBUTING.md)

## What you can do

| Try this | How it works |
| --- | --- |
| Compare approaches | Ask several assistants the same question. Battle mode gives each its own Git worktree from the latest commit. You pick the favorite and decide what to merge. |
| Get a second opinion | AI council collects independent answers, lets the assistants critique them, then asks one for a verdict. You decide when to share replies between providers. |
| Explain a line | Highlight terminal text and ask a question in a separate chat. Your original session stays in place. |
| Show a bug | Open a preview, draw on it and share a screenshot. Record a bug can replay up to 40 button and tab clicks on a local page. |
| Review changes | Select changed lines and collect review notes. Prove it works looks for recorded test results in the current Claude or Codex session. |
| Sketch together | Turn text into a flowchart or checklist. Compare earlier canvas steps and circle a detail to discuss. |
| Stay focused | Minimize busy windows with Quiet mode. Ghostdesk brings them back when work finishes, fails or needs an answer. |
| Keep a project moving | Queue a follow-up for a busy chat, or preview a [handoff](modules/carry/README.md) before another assistant takes over. |
| Catch up | Run `./gdesk recap --away` to find questions and finished work. [Search saved conversations](modules/search/README.md) with `./gdesk search --past "menu fix"`. |
| Open a result | Press **⌃⌘E** to open the latest page, file or picture the current chat made. Hold **⌃⌘** to see the keyboard shortcuts. |

## Quick start

You'll need a Mac running macOS 14 or later, a desktop session, Git, Python 3.9+ and Apple Command Line Tools with Swift 5.10 or later. Install the tools with `xcode-select --install` if needed. [Ghostty](https://ghostty.org/) in `/Applications` supplies optional themes and shell integration.

Copy this repository’s HTTPS URL from **Code**. In Terminal, run the following commands, replacing `REPOSITORY_URL` with that URL.

```sh
git clone REPOSITORY_URL Ghostdesk
cd Ghostdesk
./build.sh
open dist/Ghostdesk.app
```

The first build downloads a pinned GhosttyKit framework (about 130 MB) and verifies its SHA-256 checksum. The app is built and signed locally. To install it in `~/Applications`, run `./install.sh`. Keep the checkout in a trusted folder. The app loads its commands and add-ons from there, so rebuild if you move it.

### Your first minute

1. Press **⌘N** for a second terminal. Drag it over the first until it glows, then release. **Chat → Split Off This Chat** separates them again.
2. Press **⌃⌘K** to open Canvas. Choose **Checklist**, press **⌘Return** and tick a box.
3. From a terminal in the checkout, try `./gdesk doctor` and `./gdesk help`. You can use the terminals and canvas without an AI account.
4. To use assistants, install and sign in to their command-line tools separately. Choose **Chat → Ask Several AIs…** or try **Show → Tools…** in a Git project.

Ghostdesk works with terminal programs including Claude Code, Codex, Grok, Antigravity, Cursor and OpenCode. History and status support varies by client. The alternate Claude and Codex entries expect optional `claude2` and `codex2` launchers. The [Limits panel](modules/limits/README.md) accepts a user-supplied command.

## What stays on your Mac

Ghostdesk reads local session logs and terminal output to find chats and show status. Session IDs, queued messages, project paths, browser URLs, canvas content and some add-on reports can persist in `~/Library/Application Support/Ghostdesk`. A chat can keep running after quit if you choose **Keep running**. Notifications may show questions.

Use **Chat → Do This Next…** for automatic delivery. An idle chat can receive the task immediately. For a draft you want to send yourself, use **Show → Tools… → Do this next**. Before sharing history with a different provider, preview the message with `./gdesk carry 3 codex --show`, replacing 3 with your chat number. The filter can miss private details.

**Show → Skills** lists bundled and locally installed guides. You can add your own at `~/.ghostdesk/skills/NAME/SKILL.md`. See the [Guide Library](modules/skills/README.md) for the optional tool catalog.

The `gdesk` command uses a local socket. Programs running as your Mac user can interact with chats through it. Use trusted add-ons and review excerpts, files and screenshots before sending them. AI prompts and shared replies go to the providers you choose and count toward their usage limits. Online GitHub checks use your existing GitHub CLI login.

## Make it yours

Fork Ghostdesk, adapt it or send a pull request. [Contributing](CONTRIBUTING.md) explains the test suite and how to suggest a change. [Add-ons](modules/README.md) are a good place to start. For a bug, use a small example with made-up data and follow the [privacy guidance](SECURITY.md).

Ghostdesk is available under the [MIT License](LICENSE). See [third-party notices](NOTICE.md) for the terminal engine and other credits.
