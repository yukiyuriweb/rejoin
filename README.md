# Rejoin

A lightweight, native macOS list of your coding-agent sessions — [Codex](https://github.com/openai/codex), [Claude Code](https://github.com/anthropics/claude-code), [Antigravity CLI](https://antigravity.google) and [GitHub Copilot CLI](https://github.com/github/copilot-cli) — grouped by working directory, so you can pick one up again in the terminal.

- Sessions from every tool in one list, the most recently used first, with a sidebar to narrow them to one tool or one working directory
- Pick a session to read its conversation — your messages and the agent's replies with their Markdown (headings, lists, tables, code), and tool calls folded into a count
- Double-click a session (or press Return) to resume it in a new [Ghostty](https://ghostty.org) tab in its directory; without Ghostty, in a new Terminal window
- ⌘C copies a one-line reference to the session — tool, ID, title, directory and transcript file — to paste into a new session so the agent can look it up; right-click for the ID, title or resume command alone
- Pin one or more active sessions from the toolbar, with ⌘P, or by right-clicking to keep them in a **Pinned** section at the top of the list (newest first); archiving a pinned session unpins it automatically
- Archive or restore sessions from the toolbar or right-click menu. Switch between **Active**, **Archived**, and **All** at the top of the session list. The list opens in **Active**.
- Select one or more Codex or Claude Code sessions and delete them from the toolbar, with ⌘⌫, by pressing Delete (⌫) in the session list, or by right-clicking: Codex sessions are deleted for good with `codex delete`, and a Claude Code transcript goes to the Trash with its folder of sub-agents and tool results
- Select a directory and click **Update Project History** to keep a history of the project in one Claude Code session. Rejoin writes the conversations of the sessions in that directory and below it that were updated since the last update (your messages and the agent's replies, without tool calls) to a Markdown file in `~/Library/Caches/local.rejoin/history/`, with instructions at the top, and opens the history session in the terminal to read it: `claude --session-id` the first time, `claude --resume` after that. The history session is pinned; its latest reply is the whole history, covering each feature's current behavior, why it was chosen and what was rejected, with the sessions it came from. Resume it to discuss a new feature with the history at hand
- Window › Statistics charts how many sessions you worked on each day for the last week or month, or each month for the last year, with the new ones at the bottom of each bar. A session counts on the days you wrote to it; the first of those is the day it was started
- Search titles and directories; View › Bigger / Smaller (⌘+ / ⌘−) change the conversation's text size
- Reloads when the app comes to the front, or with ⌘R
- Shows 5-hour and weekly subscription quota remaining and reset times for Claude Code and Gemini from the macOS menu bar
- Written in Swift with SwiftUI only — no Electron, no dependencies

| Tool | Read from | Resume command |
|---|---|---|
| Codex | `~/.codex/state_*.sqlite` (user-started threads) | `codex resume <id>` |
| Claude Code | `~/.claude/projects/*/<id>.jsonl` (sub-agents left out) | `claude --resume <id>` |
| Antigravity CLI | `~/.gemini/antigravity-cli/conversation_summaries.db` (top-level conversations whose `conversations/<id>.db` still exists, as in `agy conversations list`) | `agy --conversation <id>` |
| Copilot CLI | `~/.copilot/session-store.db` | `copilot --resume=<id>` |

A tool that is not installed is simply skipped. Codex compresses older conversations to `.jsonl.zst`; reading those needs the `zstd` command (`brew install zstd`). Antigravity keeps each conversation's steps as undocumented protobuf in `~/.gemini/antigravity-cli/conversations/<id>.db`; Rejoin reads the user and agent text from there, and falls back to the text Antigravity indexes for search when that file is missing.

The first time Rejoin opens a terminal tab, macOS asks to let it control Ghostty or Terminal.

Rejoin opens each tool's databases read-only. Codex archiving and restoring use `codex archive` and `codex unarchive`, so those changes are shared with Codex. Restore an archived Codex session in Rejoin before resuming it. Rejoin stores archive status for Claude Code, Antigravity, and Copilot in its own preferences.

Rejoin deletes Codex sessions through `codex delete --force`, Antigravity conversations through `agy conversations clean --yes`, and moves Claude Code's files to the Trash. It runs Codex and agy commands in a login shell so they are found on your PATH. An Antigravity conversation open in another agy process is not deleted. Copilot sessions cannot be deleted. The files Rejoin reads are internal to each tool, so a future update may change their format.

## Usage limits

Click the gauge icon in the macOS menu bar to see your usage and reset times in local time. Gemini reads the active Antigravity account's Gemini model limits through `agy usage --json`. Open the panel or click its refresh button to reload usage. A missing or expired window displays `—` until a current value arrives.

Closing the Rejoin window removes it from the Dock and the ⌘Tab switcher while keeping the gauge in the menu bar. Open the usage panel and choose **Open Rejoin** to bring the window back. The **…** menu lets you refresh, toggle Open at Login, or quit.

Claude Code reports limits through its [status line](https://code.claude.com/docs/en/statusline) after an API response on supported plans. Set up the connection once in your Claude Code settings, normally `~/.claude/settings.json`.

- If you already have a `statusLine.command`, open the **Claude Code** setup menu in the usage panel and choose **Copy Claude Code Usage Pipe**. Prepend the copied text to the existing command. If the existing command contains several shell statements, group those statements with `{ …; }` so that the original command block receives the input. Keep the other settings in `statusLine`.
- If you have no status line, choose **Copy Claude Code Usage Command** and set `statusLine` to an object with `"type": "command"` and the copied text as its `"command"` value.

Start a new Claude Code session and let it finish a response, then open or refresh the usage panel. Rejoin shows the last quota data it received and its receipt time. The bridge stores only quota values, reset times, and the receipt time. If the app moves, copy the command again from its new location.

## Android session viewer

Rejoin for Android reads all sessions uploaded from the Mac app, including archived sessions. It supports search, archive filters, conversation rendering, and offline reading of the conversations from the last successful sync.

1. In Google's [Personal mode setup](https://console.cloud.google.com/auth/overview/personal), sign in with the account that will hold the conversations. Create a Personal project and a **Desktop app** OAuth client. Download its JSON from **Google Auth Platform → Clients**.
2. [Enable Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com) for that project. In **Google Auth Platform → Data Access**, add `https://www.googleapis.com/auth/drive.appdata`.
3. Build the Android APK with Expo Build. In the same Google project, create an **Android** OAuth client with package name `local.rejoin.mobile` and the SHA-1 of the certificate that signs the APK you install. If you use another signing key for a development APK, register that fingerprint separately. Android uses Google's native authorization with the registered package and certificate. Only the Mac setup uses the downloaded Desktop app OAuth JSON.
4. On the Mac, open **Mobile Sharing**, select **Connect with OAuth JSON**, and choose the Desktop app JSON. Complete the browser prompt with the Personal mode account. Choose **Sync Now** to send the first copy. Turn on **Sync automatically every 5 minutes** to send later changes while Rejoin is running and the Mac is awake.
5. On Android, choose **Connect Google Drive** and use the same account. Tap **Sync** whenever you want to pull changes.

The Personal mode project is tied to its creator's Google account. The Android EAS build configuration is in [mobile/eas.json](mobile/eas.json). To build from another Expo account, link `mobile/` to a project in that account first.

```sh
cd mobile
npm ci
npm run typecheck
npx eas-cli build --platform android --profile preview
```

The `preview` profile builds an ARM64 (`arm64-v8a`) APK for the Solana Seeker.

Install APK version 0.1.6 or later to receive app updates from the `preview` channel. Per-conversation sync is available after the corresponding update has been applied. The app checks for updates in the background on cold launch and applies downloaded updates on the next launch. This works separately from manually syncing conversations in Google Drive.

Publish changes to JavaScript, styles, or bundled images from `mobile/` with the installed APK's `expo.version`:

```sh
npx eas-cli update --channel preview --platform android --environment preview --input-dir .expo/ota-export --message "Describe the update"
```

For changes to the Android native modules, Expo SDK, or native configuration, increment `expo.version` and `android.versionCode` and build a new APK.

Drive stores one app-private file per conversation and a list of the current files. Use one Mac as the writer. The Mac publishes the new list after all referenced files have been uploaded. It then removes the old single-file export (`rejoin-sessions.json`), if present, and retries any failed cleanup during the next sync. Sync on the Mac first to populate the new format.

The export contains titles, timestamps, archive and pin status, messages, and tool-call counts. Titles and message text can include private information. Android downloads only changed conversation files and keeps a local copy for offline reading. **Clear local copy** removes that device's copy. Disconnecting Drive on the Mac turns off automatic sync and removes its credentials from Keychain. The shared files stay in Drive.

## macOS requirements

- macOS 26 or later
- Xcode or the Xcode Command Line Tools (Swift 6)

## Build

```sh
./build.sh
```

This produces `build/Rejoin.app`. `./build.sh --install` also copies it to `~/Applications`.

The app icon is drawn by `scripts/make-icon.swift` at build time. UI strings are English in code; other languages live in `Localization/*.lproj`.

## License

[MIT](LICENSE)
