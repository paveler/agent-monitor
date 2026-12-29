<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Agent Monitor icon">
</p>

<h1 align="center">Agent Monitor</h1>

<p align="center">
  Desktop widgets for <b>Claude Code</b>, <b>Codex</b>, <b>Kimi Code</b>, <b>Grok</b>, <b>Cursor</b> (Grok Build) and <b>Antigravity</b>.<br>
  Track usage limits and see which agents are <b>waiting on you</b>.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple">
  <img alt="Windows 10/11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20WidgetKit-F05138?logo=swift&logoColor=white">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue">
</p>

<p align="center">
  <img src="docs/demo.gif" alt="Agents show up in the widget when they need you; click a row to jump to that session" width="760">
</p>

**macOS:**

```bash
brew install --cask paveler/tap/agent-monitor
```

**Windows:** download `AgentMonitor-<version>-setup.exe` from [Releases](https://github.com/paveler/agent-monitor/releases?q=win-v) (tags `win-v*`). It's a native port by [@SmileXYZ](https://github.com/SmileXYZ): the same limits and waiting list as a desktop widget with a tray icon (Claude and Codex; Kimi, Grok, Cursor and Antigravity are macOS-only for now). Details in [`windows/README.md`](windows/README.md).

---

## Why

Usage windows vary by plan. Some reset every five hours, others weekly or monthly. Agent Monitor shows how much you've used and when each limit resets without interrupting your work.

And when you run several agents at once, they quietly stall: one wants approval for a command, another asked a question, a third finished ten minutes ago. Agent Monitor shows both things at a glance: how much of your limits is left, and where work is stuck on you.

## Features

### Waiting on you

<p align="center">
  <img src="docs/waiting.png" alt="Waiting on You widget and the large limits widget" width="760">
</p>

- **Blockers first, in red.** A session shows here when it needs approval for a tool call, asked you a question, or has a plan for you to review.
- **Finished turns below.** Sessions that completed a turn and are waiting for your next prompt. Click one to open it and it leaves the list (until the agent finishes another turn). Sessions in the Claude app also leave once you open them there yourself. **Clear Finished** in the menu dismisses them all; otherwise they hide after 6 hours. Blockers stay until you actually answer them.
- **Session titles.** Each row shows the session's title (Claude Code's session title, Codex's thread name), the project folder and how long it has been waiting.
- **Click to jump.** Click a row in the widget or the menu to open that exact session: in the Claude and Codex desktop apps (via their deep links), or the right tab in Terminal and iTerm2. Other hosts (VS Code, Ghostty…) are brought to the front.
- **Real time in the menu bar.** The icon shows a count, red when something is blocked.
- **Works across surfaces.** Terminal sessions and desktop apps alike, via the agents' official hooks.
- **Dead sessions clean themselves up.** On session end, or when the agent process is gone.

### Usage limits

<p align="center">
  <img src="docs/hero.png" alt="Agent Monitor widgets in dark and light mode" width="760">
</p>

- **Real WidgetKit widget.** It lives in the widget gallery and snaps to the desktop grid like Weather or Calendar.
- **Pick your agents.** Claude, Codex, Kimi Code, Grok, Cursor and Antigravity. Turn agents on or off in the menu (**Agents**). **Agent Limits** shows the agents turned on in the menu; **Agent Limits (Custom)** shows the ones you pick: right-click it → **Edit Widget**. Small, medium and large fit three agents; extra large fits all of them.
- **Usage pace.** The filled part of each bar shows budget used. The vertical tick shows how much of the window has elapsed. A split tick and ≈ mark a monthly estimate when only the reset date is available. Amber marks usage at least five percentage points ahead of the elapsed share, and red marks an exhausted limit.
- **Four sizes.** Small uses compact bars, medium gives each agent a column, large adds the waiting list, and extra large makes room for all agents.
- **Countdowns.** Time until each window resets, updated every minute.
- **Freshness and ⟳.** The corner shows how old the numbers are ("3m ago"). Click it to fetch fresh ones; the widget redraws right away. If a fetch fails, the last known numbers stay, marked "as of 16:15".
- **Light and dark.** Follows the system appearance.
- **Menu bar companion.** Shows the current numbers and offers *Refresh*, *Launch at Login* and *Quit*.
- **Zero config.** Reuses the logins you already have in Claude Code, Codex CLI, Kimi Code, Grok CLI, Cursor and Antigravity CLI.

On a shared subscription, **Cursor / Grok** shows one weekly bar. Older Cursor plans keep their own billing cycle.

<p align="center">
  <img src="docs/cursor-grok.png" alt="Medium and small widgets with one shared weekly Cursor / Grok bar" width="626">
</p>

## Install

This section and the ones below describe the macOS app. For Windows, see [`windows/README.md`](windows/README.md).

**Requirements:** macOS 14 Sonoma or later and a local sign-in for at least one supported agent.

**Homebrew** (recommended):

```bash
brew install --cask paveler/tap/agent-monitor
```

**Or download** `AgentMonitor-<version>.dmg` from [Releases](https://github.com/paveler/agent-monitor/releases/latest), drag the app to Applications, and clear the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/AgentMonitor.app
```

> The app is signed ad-hoc but not notarized by Apple yet, so macOS refuses to open a downloaded copy. Homebrew clears the flag for you. Prefer to build it yourself? See [Build from source](#build-from-source).

Then:

1. **Launch it.** Open **Agent Monitor** from Applications. A gauge icon appears in the menu bar.
2. **Add the widget.** Right-click the desktop → **Edit Widgets…** → search **Agent Monitor** → drag a widget onto the desktop.
3. **Allow Keychain access.** macOS asks to let Agent Monitor read `Claude Code-credentials`. Click **Always Allow**. (Because the app isn't notarized, macOS may ask again after an update.)
4. **Connect your agents** (for *Waiting on you*). Click the menu bar icon → **Integrations** → **Connect Claude Code…** and/or **Connect Codex…**
   - This adds hooks to `~/.claude/settings.json` / `~/.codex/hooks.json`. Your existing hooks stay, and a backup is saved next to the file.
   - **Codex** asks you to trust new hooks once: run `/hooks` in Codex CLI, or open **Settings → Hooks** in the Codex app.
   - Restart running sessions so they pick up the hooks.
5. **Turn on Launch at Login** in the menu bar icon. The widgets show data the app collects, so keep the app running.

### Updating

```bash
brew upgrade --cask agent-monitor
```

Or download the new DMG and replace the app.

### Uninstalling

Disconnect the agents in **Integrations** (this removes only Agent Monitor's hooks), quit from the menu bar icon and remove the widgets from the desktop. Then:

```bash
brew uninstall --cask --zap agent-monitor
```

Without Homebrew: `rm -rf /Applications/AgentMonitor.app ~/Library/Application\ Support/AgentMonitor`.

### Build from source

Needs Xcode 15 or later (free from the App Store): WidgetKit extensions can't be built with the Command Line Tools alone. No Apple Developer account is required.

```bash
git clone https://github.com/paveler/agent-monitor.git
cd agent-monitor
./scripts/install.sh
```

The script builds the app, copies it to `/Applications` and launches it. To update: `git pull && ./scripts/install.sh`.

## How it works

```
┌──────────────────────┐   every 2 min   ┌──────────────────────────────┐
│  Menu bar app        │ ──────────────▶ │ ~/Library/Application Support│
│  (not sandboxed)     │   snapshot.json │   /AgentMonitor/             │
│                      │                 └──────────────┬───────────────┘
│  • Claude: Keychain  │                                │ read-only
│    → Anthropic API   │   reloadTimelines              ▼
│  • Codex: ~/.codex   │ ──────────────▶  ┌──────────────────────────┐
│    → ChatGPT API     │                  │ WidgetKit extension      │
│    (fallback: logs)  │                  │ (sandboxed)              │
└──────────────────────┘                  └──────────────────────────┘
```

| Agent  | Where the credentials come from                         | Where the usage comes from |
|--------|---------------------------------------------------------|----------------------------|
| Claude | Claude Code's OAuth token in the macOS Keychain          | `api.anthropic.com/api/oauth/usage` |
| Codex  | Codex CLI's token in `~/.codex/auth.json`                | `chatgpt.com/backend-api/wham/usage`, falling back to the latest `rate_limits` event in `~/.codex/sessions` |
| Kimi   | Kimi Code's OAuth token in `~/.kimi-code/credentials/`   | `<base_url>/usages` (`api.kimi.ai` or `api.kimi.com`, from `~/.kimi-code/config.toml`): a 5-hour window plus a weekly or monthly one, depending on the plan |
| Cursor / Grok | Cursor or Grok Build desktop sign-in | Cursor's `GetSandUsageStatus` reports the shared weekly percentage and reset. Legacy Cursor plans use `/api/usage-summary` and their own billing cycle. |
| Grok   | Grok CLI's OIDC login in `~/.grok/auth.json`             | `cli-chat-proxy.grok.com/v1/billing?format=credits`: credits for the weekly or monthly period of your plan (Grok has no 5-hour window) |
| Antigravity | Antigravity CLI's own login (Agent Monitor never reads it) | `agy usage --json`: the 5-hour and weekly limits for Gemini models |

Widgets are sandboxed and can't read the Keychain or `~/.codex`. So a small menu bar app does the fetching, writes a JSON snapshot, and the widget only has read access to that one folder.

### Waiting on you

Both agents support lifecycle hooks with nearly the same events. The installed hook runs Agent Monitor's own binary (`AgentMonitor --hook claude|codex`). It reads the event, updates a tiny per-session file in `~/Library/Application Support/AgentMonitor/sessions/`, prints nothing and exits 0, so it never changes the agent's behavior. The menu bar app watches that folder and updates instantly.

On macOS, the Codex integration also checks Codex's local read receipts every 30 seconds. This picks up completed, unread desktop turns whose hooks did not deliver a `Stop` event. Agent Monitor opens these threads directly in Codex and reads its databases without writing to them.

| Event | State |
|---|---|
| `PermissionRequest`, Claude `Notification: permission_prompt` | **Needs approval** |
| Claude `AskUserQuestion`, `elicitation_dialog` | **Question for you** |
| Claude `ExitPlanMode` | **Plan to review** |
| `Stop` (nothing running in the background) | **Your turn** |
| `UserPromptSubmit`, `PostToolUse` | working (hidden) |
| `SessionEnd`, or the agent process exited | removed |

## Privacy

- Agent Monitor sends credentials only to the corresponding provider. For Cursor, it checks the plan at `api2.cursor.sh` and reads legacy usage at `cursor.com`.
- The only thing Agent Monitor ever writes outside its own folder: an expired Claude Code token, refreshed and saved back to its Keychain item (checked after writing, and restored if anything looks off); and an expired Kimi Code token, refreshed under Kimi's own refresh lock and saved back to its credentials file; and the same for an expired Grok login in `~/.grok/auth.json`, under Grok's `auth.json.lock`. Plus the hooks you connect in *Integrations*.
- There's no analytics, no telemetry and no third-party servers.
- The snapshot file contains only percentages and reset times. Session files contain the project folder, the session title, and a one-line summary of what's pending.

## Caveats

- **The usage endpoints are undocumented.** They're what the official tools use internally, and they can change without notice. If a number disappears after an update, please open an issue.
- **Claude tokens expire.** Agent Monitor uses Claude Code CLI's token, which the CLI refreshes only while it runs (the Claude desktop app has its own login). When the token has expired, Agent Monitor refreshes it the same way the CLI does and writes it back to the Keychain, so both keep working. If that fails, the widget says *Token expired*: run `claude` in Terminal once.
- **Kimi tokens live 15 minutes.** Kimi Code refreshes its token only while it runs, so Agent Monitor refreshes it itself, taking the same lock Kimi uses so the two never refresh at once. If Kimi signs you out, the widget says so: run `/login` in Kimi Code. Kimi's *Waiting on you* isn't supported yet.
- **Cursor / Grok** shows one weekly bar when Cursor confirms a shared subscription. Existing widgets that selected both show it once. Additional paid usage is separate and excluded from the bar. Agent Monitor reads the editor session without modifying it. If macOS blocks access, choose **Refresh** in the menu and allow access to Cursor Safe Storage.
- **Standalone Grok** shows weekly or monthly credits from the CLI. If the widget says *Signed out*, run `grok login`. A shared plan uses the editor login alone.
- **Antigravity** needs the `agy` CLI in `~/.local/bin` or a Homebrew folder, and refreshes every 5 minutes. It shows the Gemini pool; the separate pool for Claude and GPT models isn't shown. If the widget says *Signed out*, run `agy` and sign in. *Waiting on you* isn't supported yet.
- **Widgets lag; the menu bar doesn't.** macOS limits how often widgets redraw on their own, roughly every 15–30 minutes for an app in the background. Click ⟳ in the widget to force a redraw with fresh numbers. The menu bar is always live.
- **Claude's usage endpoint rate-limits.** Agent Monitor polls it every 5 minutes and backs off on HTTP 429, so the Claude numbers can be a few minutes behind the Claude app.
- **Exact jumping works in the Claude and Codex apps, Terminal and iTerm2.** For terminals, macOS asks once to let Agent Monitor control them (Automation). Other hosts are brought to the front without selecting the session. The Claude and Codex deep links aren't documented APIs and may change.
- **The Codex fallback can be stale.** When the API isn't reachable, the numbers come from your last Codex session. A window that has already reset is shown as 0%.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Nothing shows in *Waiting on you* | Check **Integrations** shows the agent as connected. Restart running sessions. For Codex, trust the hooks via `/hooks` or Settings → Hooks. |
| Widget says **No data yet** | Click the menu bar icon: do numbers show there? If yes, remove the widget and add it again (macOS caches old builds). |
| **Not signed in to Claude Code** | Run `claude` and log in, then click **Refresh**. |
| No Keychain prompt and no Claude data | Open **Keychain Access**, find `Claude Code-credentials`, and allow Agent Monitor under **Access Control**. |
| Widget gallery shows an old version | Run `killall chronod` (or `./scripts/install.sh` if you build from source), then remove the widget and add it again. |
| Widget doesn't appear in the gallery | Make sure the app is in `/Applications` and has been launched once. Then log out and back in. |
| *"Agent Monitor" can't be opened* or *is damaged* | Run `xattr -dr com.apple.quarantine /Applications/AgentMonitor.app`, then open it again. |
| Build fails with *requires Xcode* | Run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`. |

## Development

```
App/      menu bar app: fetching, hooks handler and installer, menu
Widget/   WidgetKit extensions: timeline providers and SwiftUI views
Shared/   models, snapshot and session stores, app icon assets
tools/    icon generator and README preview renderer
windows/  Windows port: a Tauri tray app with a desktop widget (see windows/README.md)
```

- The project is described in [`project.yml`](project.yml) ([XcodeGen](https://github.com/yonaskolb/XcodeGen)). The generated `AgentMonitor.xcodeproj` is committed, so XcodeGen is optional.
- Regenerate the icon: `swift tools/make_icon.swift icon.png`.
- Re-render the README images and `demo.gif` from the real widget views: `tools/render-previews.sh` (the GIF needs `ffmpeg`).
- Build a release DMG (universal, ad-hoc signed): `scripts/release.sh` → `build/release/`.

PRs welcome. Ideas on the list: notifications near the limit, usage history sparkline, jumping to the exact terminal tab, and more agents (Gemini CLI).

## License

[MIT](LICENSE). Not affiliated with Anthropic, OpenAI, Moonshot AI or xAI. Claude, Codex, Kimi and Grok are trademarks of their respective owners.
