# Claude2Codex

Move local Claude Code conversations into the Codex desktop app on macOS 14 or later. Preview 0.5.1. [简体中文](README.md)

## Install

1. Install ChatGPT.app or Codex.app with its bundled Codex service in Applications. No Claude sign-in, separate CLI or Terminal window is required.
2. Unzip the release and open Claude2Codex.app. When first opened outside Applications, the release copies itself to `/Applications` or, if that directory is not writable, `~/Applications`. It checks the copy’s signature and launches it. It keeps the original download.
3. Opening the same download again opens the installed copy. The app asks before replacing an older version. Quit that version first. A conflicting file is left intact and you can run the downloaded copy in place.

The preview has an ad hoc signature and has not been notarized. Security settings on another Mac may prevent the first launch. Automatic installation starts once macOS allows the app to open.

## Transfer conversations

1. The app scans `~/.claude/projects/*/*.jsonl` regardless of age. English, Simplified Chinese, Traditional Chinese and Japanese are available at the bottom of the sidebar. This setting does not translate conversation contents.
2. Browse by project, search preview titles, or use Regular Chats to exclude detected scheduled tasks. Identical task names or conversation titles collapse within a project. Latest Only uses source file modification time. Selecting a group includes collapsed results.
3. Review all selections under Selected, including those hidden by a filter. Choose Continue to preview destinations, storage requirements, scheduled tasks and unavailable folders. Previewing does not create projects or import chats.
4. Finish active Claude Code sessions and try one non-sensitive conversation first. Import into Codex starts the transfer. Stopping finishes the current batch of up to ten. Leave the app open until it finishes.
5. Open the corresponding project in Codex or search for an imported conversation. Reopen the desktop app if its sidebar has not refreshed. Transfer History shows batch results, opens backups, retries pending assignments and can archive newly imported threads. Archiving also hides later replies. Restore them in Codex. Archiving leaves projects and originals in place.

Use ⌘R to rescan, ⇧⌘H for history and ⌘Return to review the selection.

## Project matching

- The full folder path identifies a local Codex project. Primary and secondary folders are eligible. Choose a project if multiple projects share the folder. If none matches, Claude2Codex creates a project only after a new conversation imports successfully. Separate folders with the same name stay separate. A parent folder suffix helps distinguish new names.
- Conversations from `<project>/.claude/worktrees/<name>` join the parent project and keep their working directory by default. Temporary Claude chats stay unassigned. Each conversation remains a separate thread.
- Codex can skip conversations whose working folders no longer exist. In the review window, use the missing-folder menu to pick the new location of a moved project, switch a removed worktree to its main folder or give each missing temporary chat a separate empty folder under `~/Library/Application Support/Claude2Codex/Temporary Workspaces`. Choose trusted folders. Codex will use them when resuming the chat.
- Only opted-in chats with missing folders use a temporary copy with updated top-level `cwd` values. Originals and backups stay unchanged. The app cleans up temporary import copies after processing and checks Codex import history to recognize a restored original and its relocated copy. This does not restore files or Git branches.

## Data and compatibility

The app prefers ChatGPT.app when both supported apps are installed, and targets `~/.codex`. It uses the desktop service’s experimental `externalAgentConfig/import` with sessions only, plus `project/list`, `project/create` and `thread/metadata/update` for project assignment. It does not edit the Codex database or sidebar preferences directly. Claude2Codex does not upload transcripts itself. Codex services follow their own account, connection and data settings.

Each transfer stores plaintext backups and a results.json report in `~/Library/Application Support/Claude2Codex/Batches`. Keep these private and intact for retry and archive actions. Allow extra storage for Codex and temporary copies. Starting with 0.5, verified means a thread ID, working directory and project assignment were read back. Skipped means a prior import was found or no new conversation was returned. Retry Grouping acts on projectPending records without importing chats again. It does not move chats assigned elsewhere. Review missingFolder records and interrupted transfers before retrying.

Desktop service changes may affect compatibility. Titles, tools, attachments, timestamps and sidebar visibility can differ in Codex. Nested subagents, symbolic links and files without readable user text or an absolute working directory are skipped.

## Development

With Xcode 26 or newer, run `./build.sh` for a development build without automatic installation. Use `./build.sh --release` for an auto-installing app and a ZIP for the build machine’s architecture under `.build/`. The script checks all four languages, tests migrations in an isolated home with synthetic conversations and tests installation and updates inside disposable directories. It does not send model messages or verify the real desktop sidebar.

Claude2Codex is an independent utility. Product names and marks identify the source and destination.
