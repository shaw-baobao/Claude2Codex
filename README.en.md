# Claude2Codex

Move local Claude Code conversations into the Codex desktop app on macOS 14 or later. Version 0.4.1 is a preview. [简体中文](README.md)

## Using the app

1. Install ChatGPT.app or Codex.app with the bundled Codex service in Applications. No separate CLI installation, Terminal window, or Claude sign-in is required.
2. Open Claude2Codex.app. It scans local transcripts in `~/.claude/projects/*/*.jsonl`. Select a language at the bottom of the sidebar to override the system language. English, Simplified Chinese, Traditional Chinese, and Japanese are available. Conversation contents are unchanged.
3. Browse by project, search titles, or use Regular Chats to exclude detected scheduled tasks. Expand groups to choose individual sessions. Latest Only uses file modification time within a group. Selecting a group includes collapsed results. Review all selections in Selected, including those hidden by a filter.
4. Choose Continue to review counts, source size, available storage, and any hidden selections. Finish active Claude Code sessions and try one non-sensitive session first. Import into Codex starts the transfer. Stopping finishes the current batch of up to ten. Keep the app open until it finishes.
5. Open the original project in Codex to find imported conversations. Missing folders can prevent resuming a chat. Transfer History shows batch results, opens backups and archives newly imported threads. Archiving also hides later replies. You can restore archived threads in Codex.

Use ⌘R to rescan, ⇧⌘H for history, and ⌘Return to review the selection.

## Data and compatibility

The app uses the desktop app’s experimental `externalAgentConfig/import` service with sessions only. It prefers ChatGPT.app when both supported apps are installed, and targets `~/.codex`. The service controls conversion and duplicate detection. Titles, tools, attachments, timestamps, original grouping and sidebar visibility may differ in Codex. Worktrees and temporary workspaces are grouped for display. Each transfer retains its original directory. Nested subagents, symbolic links and files without a usable text turn or absolute path are skipped.

Each batch creates plaintext copies in `~/Library/Application Support/Claude2Codex/Batches`. Keep these private. The source size excludes additional Codex storage. Review results.json before retrying interrupted transfers. Verified means that an imported ID and working directory were read back. Skipped means no new thread was reported. Claude2Codex does not upload transcripts itself. Codex services follow their own account, connection and data settings.

## Development

With Xcode 26 or newer, run `./build.sh`. It checks the four localization bundles and runs synthetic migration tests in an isolated home, then builds and ad hoc signs `.build/Claude2Codex.app`. The app is not notarized. Tests do not send new messages to models or confirm the real desktop sidebar. Claude2Codex is an independent utility. Product names and marks identify the source and destination.
