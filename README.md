<img src="docs/AppIcon.png" width="100" height="100" align="right" alt="Claude2Codex">

# Claude2Codex

**English** · [简体中文](README.zh-CN.md)

Copy local Claude Code conversations to the **Codex desktop app**. Preview where each chat will go, reuse existing projects and keep the original files on your Mac.

**[Download Claude2Codex.dmg](https://github.com/shaw-baobao/Claude2Codex/releases/latest/download/Claude2Codex.dmg)** · [Release notes and SHA-256](https://github.com/shaw-baobao/Claude2Codex/releases/latest)

macOS 14 or later · Apple silicon and Intel · No Terminal required

## Why I built this

Claude bans accounts a little too readily for my liking. When mine got banned, my Claude Code conversations were still on my Mac. I built Claude2Codex so I could pick up where I left off in Codex.

## Install

1. Make sure ChatGPT.app or Codex.app with the bundled Codex service is in Applications. You need your local Claude Code history. You can use it without signing in to Claude or installing a separate CLI.
2. Quit any older copy of Claude2Codex. Open **Claude2Codex.dmg** and double-click **Claude2Codex** to install and launch it. You can also drag it to **Applications** and open it there.
3. Eject the disk image once the installed app opens. Next time, launch Claude2Codex from Applications.

> [!NOTE]
> This preview is ad hoc signed and has not been notarized by Apple. macOS may block the first launch. Automatic installation starts once macOS allows the app to open.

The automatic installer uses `/Applications` or, if that folder is not writable, `~/Applications`. It checks the installed copy and asks before updating an older version. Opening the same download again opens the installed app. If a different item occupies the same path, it stays intact and you can run the downloaded copy in place.

## Transfer conversations

1. The app scans `~/.claude/projects/*/*.jsonl` regardless of age. English, Simplified Chinese, Traditional Chinese and Japanese are available at the bottom of the sidebar. This setting does not translate conversation contents.
2. Browse by project, search preview titles, or use **Regular Chats** to exclude detected scheduled tasks. Identical task names or conversation titles collapse within a project. Selecting a group includes collapsed results.
3. Sort by **Size** or **Last Message**. Project dates, group dates and **Latest Only** use the last timestamped user or assistant text in each transcript. Tool output, API errors and file modification times are ignored. A dash means no valid time was found. Undated chats sort last by time.
4. Review all selections under **Selected**. Choose **Continue** to preview destinations, scheduled tasks and unavailable folders. The info button shows backup details and available space. Choose **Cancel** to keep your selection without importing anything.
5. Finish active Claude Code sessions and try one non-sensitive conversation first. Select **Import** to start. Stopping finishes the current batch of up to ten. Leave the app open until it finishes.
6. Open the corresponding project in Codex or search for an imported conversation. Reopen the desktop app if its sidebar has not refreshed. **Transfer History** shows batch results, opens backups, retries pending assignments and can archive newly imported threads. Archiving also hides later replies. Restore them in Codex. Archiving leaves projects and originals in place.

Use ⌘R to rescan, ⇧⌘H for history and ⌘Return to review the selection.

### If a verified project is missing from the sidebar

New transfers also save project links in the desktop sidebar on supported versions. If you imported earlier, open **Transfer History → Repair Sidebar**, check the project names and count, then confirm. If the window still shows the previous list, finish your active tasks, quit Codex completely and reopen it. There is no need to import again.

This step checks the local service and updates only missing links in the recognized SQLite settings store (`~/.codex/.codex-global-state.sqlite`). The older JSON file is ignored. Each change saves the affected settings as a private plaintext backup named `Sidebar-….json` in the batch folder. Keep it private. Existing assignments, pins and project order are preserved. Conflicts or an unsupported format leave the sidebar unchanged.

## Conversation dates

When Codex sorts by last update, newer conversations appear first. Claude2Codex uses the first and last dated text messages for the creation and update times. It leaves pinned chats and your sort preferences alone.

For an earlier transfer, choose **Transfer History → Restore Dates**. This can also help if opening a chat in Codex saves new settings and moves it to the top. Claude2Codex skips chats with later turns and any it cannot safely match. The batch date always shows when the transfer ran.

## Project matching

When a folder has no matching project, choose **New Project…** in the review window to edit the suggested name. **Done** updates the preview. **Import** creates the project when the first chat succeeds. You can keep the suggested name and go straight to **Import**.

- The full folder path identifies a local Codex project. Primary and secondary folders are eligible. Choose a project if multiple projects share the folder. Separate folders with the same name stay separate. A parent folder suffix helps distinguish new names.
- Conversations from `<project>/.claude/worktrees/<name>` join the parent project and keep their working directory by default. Temporary Claude chats stay unassigned. Each conversation remains a separate thread.
- Codex can skip conversations whose working folders no longer exist. In the review window, use the missing-folder menu to pick the new location of a moved project, switch a removed worktree to its main folder or give each missing temporary chat a separate empty folder under `~/Library/Application Support/Claude2Codex/Temporary Workspaces`. Choose trusted folders. Codex will use them when resuming the chat.
- Only opted-in chats with missing folders use a temporary copy with updated top-level `cwd` values. Originals and backups stay unchanged. The app cleans up temporary import copies after processing and checks Codex import history to recognize a restored original and its relocated copy. This does not restore files or Git branches.

## Data and compatibility

The app prefers ChatGPT.app when both supported apps are installed, and targets `~/.codex`. It uses the desktop service’s experimental `externalAgentConfig/import` with sessions only, plus `project/list`, `project/create` and `thread/metadata/update` for project assignment. Claude2Codex does not upload transcripts itself. Codex services follow their own account, connection and data settings.

Date restoration updates the session header timestamp and file modification time for verified imports only. If the indexed dates differ, the app also updates that thread’s creation and update fields in the local Codex database (`state_5.sqlite`) in a transaction. Previous values are saved in the batch folder. An unsupported format or busy database can leave dates unchanged. Check `datesRestored` in the report or retry from Transfer History.

Each transfer stores **plaintext backups** and a `results.json` report in `~/Library/Application Support/Claude2Codex/Batches`. Backup numbers start at zero and match the array indexes in the report. Keep these files private and intact for retries and archiving. Leave extra space for the imported chats and any temporary copies.

| Report status | What it means |
| --- | --- |
| `verified` | Since version 0.5, the app has checked the imported thread ID, working directory and project assignment with the local service. Sidebar visibility is checked separately in the desktop app. |
| `skipped` | The service found a previous import or returned no new thread. |
| `missingFolder` | Restore the original folder or choose a replacement. |
| `projectPending` | Use **Retry Grouping** in **Transfer History**. This keeps the existing import and respects later manual assignments. |
| `failed`, `unknown`, `pending`, `unverified` | Check the Codex import history before retrying. An interrupted batch may contain imports missing from the report. |
| `archived` | The thread is archived. You can restore it in Codex. |

Desktop service changes may affect compatibility. Titles, tools, attachments, timestamps and sidebar visibility can differ in Codex. Nested subagents, symbolic links and files without readable user text or an absolute working directory are skipped.

## Development

Build on a Mac with Xcode 26 or newer and a supported desktop app installed. Packaging also requires Python 3.11 or newer.

- `./build.sh` runs the tests and creates a development app in `.build/` with automatic installation disabled.
- `./build.sh --release` builds a universal app with automatic installation enabled, mounts and checks the disk image, then writes `.build/Claude2Codex.dmg` and its `.sha256` file.
- In [GitHub Actions](https://github.com/shaw-baobao/Claude2Codex/actions/workflows/package.yml), choose **Run workflow** for a downloadable test DMG. To publish a release, increment both version fields in `Info.plist` and push a matching tag such as `v0.5.2`. The workflow checks the version and publishes the DMG and checksum to GitHub Releases.

The tests check all four languages, use synthetic conversations in an isolated home and exercise installation and updates in temporary folders. GitHub runners use a pinned Codex service for tests only. The DMG does not include that service. Tests send no model messages and do not check the live desktop sidebar.

## License

Claude2Codex is available under the [MIT License](LICENSE).

Claude2Codex is an independent utility. Product names and marks identify the source and destination.
