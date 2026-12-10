# Agrypnos code and health review: 2026-12-10

Branch `review/2026-12-10-code-health`, cut from `dmg-release-docs` at `b03899a` (main plus 16 commits). This is a report only. Nothing in the code was changed.

## How the review was done

- Seven reviewers each read one area in full:
  - Core watch engine and power rules
  - Mac runtime and power adapters
  - agent busy detection
  - Telegram and Discord
  - question relay and hooks
  - popover, hotkey, copy and scripts
  - architecture
- Every finding in "Fix first" was re-checked against the code and its callers before it went into this report. Many were reproduced with throwaway tests or scripts. Those ran against copies in the session scratch folder, never against this repo.
- Commands run:
  - `swift test`: 924 tests pass.
  - `swift test --sanitize=thread`: 924 pass, with no Thread Sanitizer reports.
  - `xcodebuild` (Debug): succeeds, with about 60 Swift 6 concurrency warnings and 7 AppIcon size warnings.
  - `Scripts/check-file-sizes.sh`: passes.
  - Real `ps` and `ioreg` on this Mac, a Mac16,12 (M4) on Darwin 25.5.
- Not done:
  - The app was not run.
  - No `pmset`, no bot traffic and no live agent sessions.
  - Anything marked **Mac check** still needs a real Mac.
- Tooling notes:
  - `/thermo-nuclear-code-quality-review` and `/improve-codebase-architecture` are not installed here. The architecture section uses the deep-module vocabulary from the `codebase-design` skill instead.
  - The codegraph server was down, so all reading used grep and file reads.

Confidence labels:
- **Proved**: a test or script reproduced it.
- **Read**: confirmed by reading the code and its callers.
- **Likely**: the code path is confirmed but the real-world trigger was not reproduced.
- **Speculative**: an educated guess.

## Verdict

Core is careful, small-moduled and well tested. The lid gate, the Power A/B exclusivity, and the rule that a missing brightness capture is never written all held up under hostile reading.

The risk sits at the edges, and the bugs fall into four groups:

1. **Silent "never idle" states.** Several rare conditions make every agent check read as "unknown". Agents mode then never ends and the Mac stays awake all night with the lid closed. The user is never told why.
2. **Process classification gaps.** Some real agent runs are invisible to the probe, so the idle wait can end and the Mac can sleep mid-run.
3. **Two remaining routes for bot commands sent during sleep.** Through these, a command can still run on wake.
4. **The sleep decision lives in six places.** Several drift bugs come straight from that spread.

There are no critical bugs. Nothing destroys user data except one narrow `settings.json` merge case (Q11).

---

## Fix first

### 1. A failed wake-hold clear after the idle wait leaves Agents mode on for good. High (rare trigger), Proved
- **Where:** `Sources/AgrypnosCore/Session/WatchEngine.swift:76-90`. `rollbackDisarmFailure` calls `engage()`, which builds a fresh `AgentSettleTracker` at `:347` and so sets `sawBusy = false`. `autoArmed` is also lost.
- **When it bites:**
  1. The idle wait ends.
  2. `disarmKernel()` can't confirm the clear, for example because `pmset -g` hits its 3-second timeout.
  3. The rollback turns the watch back on with no "busy seen this arm" record.
  4. The agents are idle, so the wait can never end again.
- **Result:** the Mac stays awake with the lid closed until the battery floor, or forever on AC. If Notif is on, the user was already told the wait ended.
- **Comparison:** a timer watch in the same position retries every tick, because the rollback restores the expired deadline.
- **Also affected:** `.questionUnanswered` shares this root cause. A rolled-back Auto-on watch later ends with a bot message instead of quietly.
- **Evidence:** two independent harnesses ran 6 and 8 simulated idle hours with no second end.
- **Rule broken:** "Agent watch: after busy this arm, the wait ending turns Keep awake off."

### 2. `.app/` anywhere in a Claude Code or OpenCode command line hides the agent. Medium-high, Proved
- **Where:** `Sources/AgrypnosCore/Agent/AgentKindClassifier.swift:8-9` and `:78-82` (Claude), `:15` and `:100-105` (OpenCode). The desktop-app checks look for `.app/` plus the tool name in the whole command line, and they run before the CLI checks.
- **When it bites:**
  - Commands such as `claude -p "fix the crash in dist/Agrypnos.app/…"`, `claude --add-dir ~/Dev/Foo.app/` or `opencode run "… build/Foo.app/…"` are classified as nothing.
  - The agent's own CPU and its commands' CPU don't count, and its transcript writes need `processRunning`.
  - The idle wait ends and the Mac sleeps mid-run.
  - Mac developers mention `.app` paths all the time; this repo's own prompts do.

### 3. "Keyboard backlight off" does nothing on this Mac. Medium, Proved on Mac16,12
- **Where:** `Apps/Agrypnos/Sources/Power/KeyboardBacklightController.swift:5-9`. The IORegistry keys it reads don't exist on this M4 MacBook. `ioreg` shows only `"KeyboardBacklight" = Yes` on IOResources.
- **What happens:** `current()` returns nil, so every confirmed close logs "keyboard off skipped: level unreadable". The Power switch silently does nothing while the caption says the backlight goes off.
- **Mac check:** other Apple-silicon models. The backlight there is probably driven by `kbd-backlight` and CoreBrightness, not these keys.
- **Rule broken:** captions say plainly what happens. AGENTS.local lists "brightness floor and keyboard off" as Mac-proven.

### 4. Telegram drains read only one batch of 100 updates, then go live. Medium, Read
- **Where:**
  - `Sources/AgrypnosCore/Notif/NotifOutboundRequest.swift:50-64`: `getUpdates` sends no `limit`, so Telegram's default of 100 applies.
  - `TelegramInbound.swift:166-176`: `acknowledging` and `promotedAfterWake` after one batch.
  - `WatchRuntime+TelegramInbound.swift:88-94`.
- **When it bites:** more than 100 updates queue while the Mac sleeps. Causes include a busy group with privacy mode off, or strangers messaging the public bot; updates from other chats still fill the batch. On wake, the user's `/arm` or `/disarm` past position 100 is applied live.
- **Rule broken:** "Bot commands that arrived while the Mac slept are never applied on wake."

### 5. Discord can replay commands sent during sleep through a reconnect during a dark wake (a brief background wake with the screen off). Medium, Likely
- **Where:** `Apps/Agrypnos/Sources/Notif/DiscordInboundGatewayClient.swift:66-69` keeps the Gateway loop alive through sleep. READY or RESUMED marks the cursor live (`DiscordGatewaySession.swift:40-52`, `DiscordInbound.swift:195-207`). `didWake` doesn't fire for dark wakes.
- **When it bites:**
  1. During a dark wake, the connection reconnects and is marked live.
  2. The Mac sleeps again.
  3. On the next dark wake, RESUME replays queued commands, and they run live.
  4. A replayed `/arm` holds the Mac awake with the lid closed, possibly in a bag.
- **Comparison:** Telegram avoids this with `heldForSleep`.
- **Mac check:** dark-wake scheduling.

### 6. Sleep panel lights a display Agrypnos never put to sleep. Medium, Proved
- **Where:** `Apps/Agrypnos/Sources/WatchRuntime+Poll.swift:386-395`. `finishDisengageHygiene` runs `.wakeDisplay` (`caffeinate -u -t 1`) on every Power B end with the lid not closed. It never checks whether `displaysleepnow` ran; Core only wakes when hygiene was applied.
- **When it bites:**
  1. Power B and Agents mode are both the defaults; the lid is open and the user is away.
  2. macOS has already put the display to sleep.
  3. The idle wait ends, and the screen lights up again in a dark room, on battery.
  4. `caffeinate -u` also counts as user activity, which restarts idle timers.

### 7. Restart, logout or shutdown with the lid closed runs `pmset sleepnow`. Medium, Likely
- **Where:** `Apps/Agrypnos/Sources/AppDelegate.swift:65-68` leads to `WatchRuntime+Kernel.swift:79-95`. Nothing checks `NSWorkspace.willPowerOffNotification`, so a system power-off is treated as the user quitting.
- **When it bites:** someone restarts the Mac remotely, or an overnight OS update or MDM restarts it, while Keep awake is on with the lid closed. Agrypnos asks the Mac to sleep in the middle of the restart.
- **Mac check:** whether sleep is honored mid-logout.

### 8. Symlinked session folders lock the watch one way or the other. Medium, Proved
- **Where:** `Apps/Agrypnos/Sources/Agent/AgentProbeService.swift:41`. `resourceValues(.isDirectoryKey)` doesn't follow a final symlink.
- **When it bites:**
  - If a root such as `~/.claude/projects` or a Cursor `agent-transcripts` folder is a symlink, every probe reads "incomplete". Agents mode never ends, and the Mac stays awake all night.
  - If a project folder inside a root is a symlink, it is skipped as a file while the probe still counts as complete. Its writes are lost, and the Mac can sleep mid-run.

### 9. One odd file makes "unknown" permanent and silent. Medium, Proved and Read
- **Where:** `AgentProbeService.swift`:
  - `:105` and `:178`: a future mtime
  - `:158` and `:165`: an unreadable folder or metadata
  - `:152`: depth over 6
  - `:169`: more than 50,000 items
- **When it bites:**
  - A file restored with a future timestamp, or synced from a Mac whose clock runs ahead.
  - A root-owned 0700 project folder left by `sudo claude`.
  - Claude Code nesting one level deeper; `subagents/workflows/wf_*` is already at depth 5 of 6 on this Mac.
- **Result:** every quiet probe returns nil, so Agents mode never ends. Nothing in the popover says why; only the streamed diagnostics do.
- **Comparison:** reading unknown as "not idle" is the safe direction, but it should not be permanent and invisible.

### 10. A Claude hook connection that has died is never noticed. Medium, Read
- **Where:** `Apps/Agrypnos/Sources/Questions/ClaudeQuestionHookSource.swift:58-77`. After reading the request, the app never watches the connection again. `finish` ignores a failed write, and `submit` always reports `.returnedToHook`.
- **When it bites:** the hook process dies without any Mac input, for example Esc from a remote session, a session closed remotely, or a crash.
  - The bot question stays answerable for up to 10 minutes and blocks the idle-wait end.
  - An answer reports success even though the write got EPIPE.
  - At 600 seconds Keep awake turns off with the message "went unanswered".
- **Status:** AGENTS.local lists this case as not yet checked on a Mac.

### 11. Hook sockets do a blocking read on the main thread. Medium (rare trigger), Proved
- **Where:**
  - `ClaudeQuestionHookSource.swift:42-52`: `serve` loops `Darwin.read` to EOF on the main actor.
  - `CodexAlertHookSource.swift:38-41`: the same.
  - `LocalHookSocket.swift:54-76`: the file descriptors are blocking.
- **When it bites:** a hook process is suspended mid-write (Ctrl+Z on the terminal's process group), or a same-user client connects and never closes.
  - The whole app freezes while `disablesleep 1` stays held.
  - That includes the UI, the 5-second poll with battery, thermal and Low Power Mode auto-off and the lid confirm, and bot inbound.
- **Evidence:** a stalled client stopped a main-queue timer completely for 4 seconds.

### 12. Hook command paths are saved once and never checked again. Medium, Read
- **Where:** `WatchRuntime+ClaudeHook.swift:59-61` and `WatchRuntime+CodexAlert.swift:61-63` write `Bundle.main.executableURL` into `~/.claude/settings.json` and the Codex hooks. Nothing re-checks them at launch, and there is no guard for `/AppTranslocation/` or `/Volumes/`.
- **When it bites:** forwarding is enabled from a translocated copy, the mounted DMG or `dist/`, or the app is later moved.
  - Every AskUserQuestion then runs a missing path, which exits 127.
  - Claude Code shows a hook error each time, and forwarding is dead.
  - The popover still says the hook is installed.
- **Related:** `:60` quotes only spaces. A `'`, `"`, `$` or backtick in the path makes `sh` exit 2, which Claude Code treats as a blocking error, so every AskUserQuestion is blocked.

---

## Everything else, by area

Severity: M = medium, L = low.

### Watch engine and preferences (Core)

| # | Sev | Where | Defect and trigger | Conf. |
|---|---|---|---|---|
| B2 | M | `WatchEngine.swift:124-126` | Switching an armed ∞, 1h or 3h watch to Agents resets "busy seen". If the agents already went quiet, the watch never ends. Needs a spec decision; see below. | Proved |
| B3 | L-M | `UserPreferences.swift:194-228`, `PreferencesStore.swift:17` | One unreadable field silently resets **all** preferences to defaults, and the next save writes over the user's settings. Examples: an unknown `DisengageReason` or duration from a newer build after a downgrade, or a wrong type. | Proved |
| B4 | L | `UserPreferences.swift:200` | A huge legacy `brightnessFloor` value traps in `Int(...)` during decoding, so the app crashes on every launch. | Proved |
| B5 | L | `WatchEngine.swift:342-343` | Re-arming while the watch-end message is still sending drops that end, so the Watch caption never shows it. | Proved |
| B6 | L | `WatchEngine.swift:261-263, 370`, `Safety.swift:73`, `LidCloseConfirm.swift:49` | The timer, the 60-second thermal rule and the lid confirm all use the wall clock. Moving the clock forward ends a timer early or skips the thermal minute; moving it back stalls the lid confirm. `systemUptime` would fix all three. | Proved |
| B7 | L-M | `Sources/AgrypnosCore/Hotkey/HotkeyChord.swift:23, 49-71` | Key labels assume a US layout, and nothing calls `UCKeyTranslate`. On AZERTY the default reads "⌥⌘A" but fires on the key labeled Q; on German layouts Y and Z come out swapped. | Proved |
| B8 | L-M | `WatchEngine.swift:84-87`, `WatchRuntime+Poll.swift:241, 297` | If the wake hold keeps failing to clear, two banners appear every 5 seconds, and each one blocks the main thread for up to 1 second. | Read |
| B9 | L | `Power/PowerStatusParser.swift:20-25` | The first `N%` in `pmset -g batt` wins. If a UPS line is listed before the internal battery, low-battery auto-off never fires. | Spec. |
| B10 | L | `Power/SudoersGrant.swift:7-14` vs `Scripts/grant.sh:17` | Two different username validators. Core accepts Unicode names, which the script then rejects. A user named "ALL" passes both, which is only theoretical. | Proved |

### Mac runtime and power

| # | Sev | Where | Defect and trigger | Conf. |
|---|---|---|---|---|
| R4 | M | `WatchRuntime+Poll.swift:23-29`, `WatchRuntime+Kernel.swift:104-116` | While Keep awake is off, Agrypnos clears **any** `disablesleep` at launch and every 60 seconds, including the user's own `sudo pmset -a disablesleep 1` or another tool's. With fast user switching, two accounts' copies fight over one hold. Design question; see below. | Read |
| R5 | L | `WatchRuntime+Kernel.swift:83-94`, `WatchRuntime+WakeRestore.swift:9-13` | Quitting under Power A with the lid closed postpones the brightness restore until wake, but the process has already exited. The panel stays at the floor and the keyboard stays off. | Proved |
| R6 | L | `Support/ProcessRunner.swift:43` | On the timeout path, `waitUntilExit` spins the main run loop. Polls and lid pulses can then run in the middle of an arm or disarm and re-assert the hold. | Proved (re-entry) |
| R7 | L | `Support/GrantAndNotify.swift:69` | The admin prompt for the grant blocks the main thread for up to 300 seconds. The menu bar, hotkey, bots and hook sockets are all dead meanwhile. | Read |
| R8 | L | `Power/PowerHygieneCoordinator.swift:189-197` | The wake-restore retries at 1.5 and 3 seconds write the capture while the ramp is running. The panel flashes to full, and any brightness the user set in those first 3 seconds is overridden. | Proved |
| R9 | L | `Power/SleepDisabledController.swift:53-75`, `AppDelegate.swift:55-62` | Nothing watches the crash-helper shell; if it is killed, a later crash leaves the hold on until reboot. Any lock, directory or spawn failure is reported as "another copy is running" and the app quits. | Read |
| R10 | L | `Launch/LaunchAtLoginController.swift:5-7` | When `SMAppService` reports `.requiresApproval`, the switch snaps back off with a generic banner and no pointer to Login Items. | Read |
| R11 | L (security) | `Support/GrantAndNotify.swift:43-47`, `Sources/AgrypnosCore/Power/GrantLaunch.swift:6` | Root runs `grant.sh` read from disk at run time, falling back to `<cwd>/Scripts/grant.sh`. On ad-hoc builds, a user-level process could swap the script between the click and authentication. Passing the script inline closes this. | Read |

### Agent busy detection

| # | Sev | Where | Defect and trigger | Conf. |
|---|---|---|---|---|
| P2 | M | `SessionFileLayout.swift:9-11` | `CLAUDE_CONFIG_DIR`, `CODEX_HOME` and `XDG_DATA_HOME` are read from the app's GUI environment, not the user's shell. With a custom config dir, the default folders are missing and read as complete idle. Only CPU then counts, and OpenCode has none, so the Mac can sleep mid-run. The hook installers ignore these variables too. | Read |
| P5 | L-M | `Support/ProcessRunner.swift:16-19`, `ProcessRecord.swift:28` | With a comma-decimal locale, `ps` prints `0,1` (seen on this Mac) and the parser reads 0 records. No agent is ever seen. Setting `LC_ALL=C` for `ps` fixes it. Rare, because GUI apps seldom carry `LANG`. | Proved |
| P6 | L-M | `AgentKindClassifier.swift:20-26` | The basename is taken from the first space-separated token. An install path containing a space, such as `~/Library/Application Support/...`, loses command CPU: in a harness, a `cargo test` at 380% CPU gave no hot PIDs. `ps -o comm=` gives the full path. | Proved |
| P7 | L | `AgentKindClassifier.swift:5-6, 12, 87` | `hasPrefix("cursor")` matches macOS's own `CursorUIViewService`, which always runs (seen on this Mac), so Cursor always reads as running. The `codex` and `claude` prefixes also catch user tools such as `claude-monitor`, whose CPU then counts. | Proved |
| P8 | L | `AgentHeuristicEngine.swift:160-171` | Long-lived servers started through a shell (MCP via `sh`, dev servers, watchers) count as the agent's commands for as long as they run. This matches the spec's wording but can keep the watch on forever. | Read |
| P9 | L | `AgentProbeService.swift:20` | `ps -ax` includes other macOS accounts' agents, whose CPU can keep this Mac awake. | Likely |
| P10 | L | `Support/ProcessRunner.swift:84-89` | The 0.2-second end-of-output wait and an empty-string fallback could let a cut-off `ps` table pass as complete. | Spec. |

### Telegram and Discord

| # | Sev | Where | Defect and trigger | Conf. |
|---|---|---|---|---|
| N3 | L | `WatchRuntime+TelegramInbound.swift:173-187`, `WatchRuntime+DiscordInbound.swift:227-266` | The `/disarm` reply is sent fire-and-forget after a synchronous `sleepnow`, so it can miss the window. Discord slash commands can show "did not respond". Later commands in the same batch still run after `sleepnow`. | Likely |
| N4 | L | `WatchRuntime.swift:439-445` | `/disarm` replies "off" before the postponed clear is verified. If the clear fails, the watch rolls back on while the bot has already said it is off. | Read |
| N5 | L | `DiscordGatewaySession.swift:34-39`, `DiscordInboundGatewayClient.swift:105, 146-148` | No 1–5 second wait before re-identifying after an op 9 (non-resumable session). Close codes are never read, so a bad token (4004) retries every 5 seconds forever with no popover error. | Read |
| N6 | L | `DiscordInboundRequest.swift:33-46`, used by `WatchRuntime+CodexAlert.swift:133-145` | Codex alerts post agent-written text with no `allowed_mentions`, no escaping and no 2,000-character cap. That text can @-ping people or roles, and anything over 2,000 characters fails. The safe `DiscordQuestionMessage.notice` builder exists but isn't used. | Read |
| N7 | L | `TelegramInbound.swift:29-44` | `/disarm@OtherBot` in a group with privacy mode off disarms this bot and, with the lid closed, sleeps the Mac. | Read |
| N8 | L | `TelegramInboundPoller.swift:39, 171-176` | Telegram 409, 401 and 429 errors retry silently every 5 seconds while the popover shows inbound as on. With two Macs on one bot, both can apply the same command. | Read |
| N9 | L | `WatchRuntime+DiscordInbound.swift:23-25, 105-149` | A cold launch with a stored wake-miss turns into a silent leftover drain, unlike Telegram. Replayed slash commands are past Discord's 3-second limit, so the "Missed while asleep." reply can't be delivered. | Read |
| N10 | L | `Support/GrantAndNotify.swift:22-26` | `UserNotify.post` blocks on a semaphore for up to 1 second, including inside the pre-sleep send window. | Read |

### Question relay and hooks

| # | Sev | Where | Defect and trigger | Conf. |
|---|---|---|---|---|
| Q4 | L-M | `WatchRuntime+Questions.swift:120-123` vs `WatchRuntime+OpenCodePlugin.swift:114-116` | A Claude question answered at the Mac after its 10-minute deadline was postponed still ends Keep awake as "unanswered". OpenCode clears this case; Claude Code doesn't. | Read |
| Q5 | L-M | `QuestionRelayCoordinator.swift:238-257` | `invalidateAll` drops records and pending edits before the final edit. Bot buttons stay live-looking after Keep awake off, `/disarm`, timer or safety ends; tapping them does nothing. | Read |
| Q6 | L-M | `Resources/agrypnos-opencode.js:98-99, 125-141` | `retryIndex` resets on `ready` before the snapshot is checked. If `question.list` changes shape in a newer OpenCode, the plugin reconnects every second forever. Each disconnect cancels that instance's questions. | Proved |
| Q7 | L | `ClaudeQuestionHookSource.swift:53-56`, `OpenCodePluginQuestionSource.swift:92` | Questions that are too big or invalid stay local with no notice on the bot, against the spec's "state that limitation". Over 1,800 UTF-16 units, more than 4 questions or more than 20 options all trigger it. | Read |
| Q8 | L | `WatchRuntime+ClaudeHook.swift:60`, `WatchRuntime+CodexAlert.swift:62` | Shell quoting only handles spaces; see Fix first #12. | Proved |
| Q9 | L | `OpenCodePluginInstaller.swift:19-25` | `XDG_CONFIG_HOME` comes from the app's environment. With a shell-set value, the plugin is installed where OpenCode doesn't look, and the popover says "Restart OpenCode once" forever. | Likely |
| Q10 | L | `LocalHookSocket.swift:14-21`, `WatchRuntime+ClaudeHook.swift:102-112` | The listener is down whenever forwarding is off, Claude isn't selected or the bot is incomplete. The installed hook then retries the missing socket for 2 seconds, so every AskUserQuestion stalls 2 seconds. | Read |
| Q11 | L | `Sources/AgrypnosCore/Questions/ClaudeHookSettingsMerge.swift:41-55`, `CodexAlertHook.swift:29-33, 65-70` | One non-object element in `PreToolUse` turns the whole array into `[]`, which deletes the user's PreToolUse hooks. Groups without a `hooks` array are dropped. The Codex merge drops a whole group on a substring match. | Proved |
| Q12 | L | `OpenCodeBridgeSocket.swift:130-134`, `WatchRuntime+OpenCodeQuestions.swift:23` | An unsupported OpenCode version is dropped silently while the popover says "Restart OpenCode once". The worker can send `ready` before the client is accepted. | Read |

### Popover, hotkey, copy and scripts

| # | Sev | Where | Defect and trigger | Conf. |
|---|---|---|---|---|
| U1 | M | `MenuBar/PopoverController+Cards.swift:260`, `PopoverController.swift:334-336, 424-428` | Typed custom minutes only save on Return. Type `90` and then click Keep awake: it arms in the previous mode (Agents by default), and the field is wiped within 5 seconds. `-30` silently becomes 1 minute, and there is no upper bound. | Proved |
| U2 | M | `HotkeyChord.swift:26-28`, `HotkeyRecorderChrome.swift:17-27` | The recorder accepts ⌘C, ⌘V, ⌘Q and ⌘W, and also ⌥-letter chords that type characters on German and French layouts. Registered as a Carbon hotkey, such a chord would take over Copy, Paste or Quit system-wide. Breaks "remappable (conflict-safe)". **Mac check.** | Proved (accepts) |
| U3 | M | `Sources/AgrypnosCore/Copy/AgrypnosCopy.swift:74-90, 258-277, 287-304` | The Watch caption and the tooltip say "brightness floor, keyboard backlight off" even when those Power switches are off. `PanelPowerMode` honors the switches; the copy doesn't. | Proved |
| U4 | M | `MenuBar/PopoverForm.swift:63-90` | `switchRow` sets no accessibility label. Keep awake, Keyboard, Floor, the four Agents switches and Launch at login all read as "switch, on". The duration control has no label, the recorder's label hides the chord, and the status item reads the same for ∞, 1h, 3h and custom. | Read |
| U6 | L-M | `AppDelegate.swift:33-35`, `GlobalHotkeyCenter.swift:47-49`, `GrantAndNotify.swift:65` | Pressing the hotkey while the grant alert is open stacks a second alert. The result can be "Keep awake stays off" while it is on, or a second admin prompt. **Mac check.** | Likely |
| U7 | L-M | `PopoverController+Notif.swift:260-261, 294-295, 345-346` vs `README.md:275` | Emptying a secret field keeps the stored secret, but the README says "Leave a bot's fields empty to skip it". The only way out is Clear, which wipes both bots. | Read |
| U8 | L | `AgrypnosCopy.swift:33-34`, `README.md:161`, `SECURITY.md:27` | Thermal help says it "sends the Mac to sleep", but sleep only happens with the lid confirmed closed. The string is on the AGENTS.local Good list, so the spec needs the same fix. | Read |
| U9 | L-M | `MenuBar/PopoverController.swift:299-301` | There is no `NSPopoverDelegate`. ⌘Tab leaves the popover up. If the recorder is listening, the global hotkey stays unregistered. When AppKit closes the popover itself, the cleanup in `close()` is skipped. `open()` leaks the previous click monitor. | Likely |
| U10 | L | `PopoverForm.swift:165` | Sliders save on every tick while dragging. Holding the battery threshold above the current charge for more than 5 seconds turns Keep awake off mid-drag. | Read |
| U11 | L | `Scripts/release-dmg.sh:26-38`, `Scripts/build-macos.sh:23` | A failure before `rm -f "$DMG"` leaves the previous release's DMG in `dist/`. `notarytool --wait` has no timeout, and the staging folder leaks on failure. `find … \| head -1` may ship a Debug or archive app; use `Build/Products/Release`. | Read |
| U12 | L | `Scripts/grant.sh:37-52` | When run by hand without root, the script checks a user-writable temp file with `visudo` and then installs it, leaving a time-of-check/time-of-use window. The app path runs as root and is not affected. | Read |
| U13 | L | `AgrypnosCopy.swift:99`, `HotkeyRecorderChrome.swift:55-60` | After a failed remap the hint says no hotkey works, but the previous chord was re-registered (`WatchRuntime.swift:352`) and still works. | Read |
| U14 | L | `PopoverController+Sections.swift:92-94` | `popover.animates = true` may still animate the height under Reduce Motion. **Mac check.** | Spec. |
| U15 | L | `Sources/AgrypnosCore/Copy/BotGuideCopy.swift:264`, `README.md:46` | The bot guide uses the phrase AGENTS.md bans ("the Mac slept"). The README presents Dim panel as the default, but new installs start on Sleep panel. | Read |

---

## Patterns behind the bugs

These are the less obvious lessons: what makes rare bugs likely here, beyond any single line.

1. **"Unknown" has no exit.** Fix first #1, #8 and #9, plus B2 and P5, all end the same way: Keep awake stays on with nothing on screen to say why.
   - A small "Agents can't be checked: <reason>" line in the Watch card would turn each of these from a mystery into a support answer.
   - So would a cap, such as unknown for 2× the wait counting as quiet with a bot note.
2. **Classification by substring on the whole command line.** #2, P6 and P7 all come from matching text in `args`. Classifying by executable path (`ps -o comm=`) and keeping `args` only for node or bun wrappers fixes all three in one place.
3. **Wake-miss is two different state machines.** Telegram uses `heldForSleep` and post-wake promotion; Discord keeps the socket open and relies on READY or RESUMED. #4, #5 and N9 live in the gap between them. One shared rule would close it, such as "the inbound cursor is live only after a drain that started after the last wake and read to empty".
4. **"Release the hold" is written out seven times.** These places each repeat disarm, rollback, apply, restore, save and notify in their own order:
   - `disarmWatch`
   - the `apply` failure branch
   - `finishTickCommands`, twice
   - the `applyUserOff` task
   - `finishQuestionUnanswered`
   - `prepareForTermination`

   #6 and R5 come from these copies drifting apart, and #7 shows that quit never asks why it is quitting.
5. **Blocking calls on the main thread.** The hook sockets (#11), the 300-second grant prompt (R7), the 1-second notification semaphore (N10) and run-loop re-entry on a `pmset` timeout (R6) all block the thread that also runs the safety checks.
6. **The app reads its own environment as if it were the user's shell.** P2 and Q9 read config variables from a GUI process; P5 passes the GUI locale into `ps`.

## Architecture and code health

Rough size:
- **Core:** 7,317 lines, 767 Linux tests.
- **App:** 8,950 lines.
- **Tests:** about 17,800 lines in total.

### Where depth is good
`QuestionRegistry`, `LidCloseConfirm`, `QuestionWaitPolicy`, `AgentSettleTracker`, `PanelPowerMode` and the `*Chrome` types each hide a lot of behaviour behind a small interface. `PopoverController` is wide, but its decisions already sit in Core types.

### Where it isn't

**WatchRuntime is the integration god object.**
- It spans 12 files and 2,454 lines, about 27% of the App.
- All 75 stored properties sit in `WatchRuntime.swift:15-100`, because extensions can't hold stored state. That is why the file is at 599 of 600 lines.
- The cap is being met by adding extension files, not by building modules.

**Sleep decisions have no single owner.** "Does this end run `sleepnow`?" is decided in six places:
- `WatchEngine.disengage:434`
- `removeSleepIfLidOpen`
- `applyUserOff:417`
- `finishQuestionUnanswered`
- `prepareForTermination`
- `PowerHygieneCoordinator.apply:49-77`

Core tests assert a `.requestSleep` command that the App later removes.

**Core code that only tests use.** `WatchEngine.applyInbound` and `applyTelegramInbound` (`WatchEngine.swift:213-250`) have 0 callers in the app and 15 in tests. They give false confidence about the real inbound path.

**Logic sitting in the wrong target.** `QuestionRelayCoordinator.swift` (453 lines) and the `ps` parser in `AgentProbeService.swift` are Foundation-only but live in the App, so their tests run only on macOS.

### Deepening opportunities, ranked

Interfaces are sketched, not designed.

1. **One sleep and post verdict for every watch end, in Core.**
   - Sketch: `SleepGate.verdict(SleepFacts) -> .sleep / .skip(reason)` and `WatchEndPost.bodies(reason:willSleep:channels:)`.
   - The runtime samples the facts (reason, raw lid, confirmed lid, seconds since input, external display) once, right before `pmset`.
   - The NilLid, UserAtMac and Deferred Mac tests become Core table tests.
   - Fixes the root of #6, #7 and R5.
   - Size: about 150–200 lines.
   - **Mac check:** I2 sleep, timer physical sleep, and an external display while in use.
2. **One bot-command path.**
   - Sketch: `BotCommand.reply(effect, channel:, controls: WatchControls, now:)`, with WatchRuntime and a test fake as its two adapters. Delete the dead `applyInbound`.
   - Discord switches to the injected `readNotifSecrets`; it currently calls `NotifSecretsStore.load()` directly 7 times and has zero runtime tests.
   - Gives one place for the wake-miss and lid-gated `/disarm` rules (#4, #5, N9).
3. **Move `QuestionRelayCoordinator` and the question timeout bookkeeping into Core.**
   - The runtime keeps four sets that copy `QuestionWaitPolicy`'s own state.
   - The 10-minute rule is a literal `600` in six places, including `agrypnos-opencode.js:171`.
   - Mostly a file move; 25 coordinator tests would then run on Linux.
4. **Make "my bot channels" one value: `BotChannels(secrets:preferences:)`.**
   - Today three different rules decide whether a channel is usable.
   - Secrets are read from disk about 25 times. That includes up to twice per 4 Hz lid pulse while the lid is confirmed closed, and on every Discord Gateway frame.
5. **Take the question sources out of WatchRuntime.** Move the OpenCode, Claude and Codex installers and their 17 stored properties into a `QuestionSources` object plus a Core `QuestionSourcePolicy`. `writeClaudeSettings` and `writeCodexHooks` are byte-identical apart from their names. This frees most of WatchRuntime's line budget.
6. **Give panel hygiene its own object.** `PowerHygieneCoordinator.apply` takes 13 parameters, 3 of them `inout`, and works on WatchRuntime's 8 hygiene properties. A `PanelHygiene` class should own that state. Do this after #1.

### Dead code and leftovers
- **Old OpenCode server form:** `OpenCodeEventFrames.swift` and `NotifSecretsStore.setOpenCodeQuestions` have no callers, and `NotifSecretsPayload.openCodeQuestions` is still saved. An old OpenCode server password can survive in `notif-secrets.json` with no UI to clear it.
- **`SleepDisabledParser.parse`** (`PowerStatusParser.swift:59-67`) is unused. It still treats a missing line as "cleared", the very behavior the 2026-11-24 fix removed. Delete it before someone wires it back in.
- **Test-only:**
  - `TelegramInboundCopy.reply`, which hard-codes `sleepRequested: false`, and `DiscordInboundCopy.reply`
  - `LidSamplePolicy.runsConfirmPulse` and `samplesOnTick`
  - `HygieneRestore.keyboardBrightnessToRestore` and `shouldRestoreAfterDisengage`
  - `SessionFileLayout.classify` and `isSubagentSessionPath`
  - `SessionWalkBudget.walksKind`
- **Zero callers:** `MachineSensors.isClosed` and `KeyboardBacklightController.setOff`.
- **Never read:** `PopoverController.questionNotificationsBeta` and `notifClearButton`.
- **Unused parameters:** `rollbackDisarmFailure(lidClosed:)` ignores its argument. `TelegramInboundDisarm.shouldRequestSleep` is the identity function.
- **Scripts:**
  - `Scripts/check-popover-anchor-macos.*` is referenced only by itself. Every run leaves an `agrypnos-anchor-check-<UUID>` defaults domain behind; there are 16 on this Mac.
  - `check-agent-probe-macos.swift` isn't run by anything.
  - `Scripts/probes/opencode-plugin-question.js:89` hard-codes OpenCode 1.18.32.

### Duplication
- **Secret setters:** six `setNotif*` setters (`WatchRuntime.swift:255-321`) and six matching popover commit handlers (`PopoverController+Notif.swift:250-350`).
- **Bot command handlers:** the Telegram and Discord arm, disarm and `/status` handlers.
- **`SafetyInputs`** is built in four places; the fallbacks mix a stale battery reading with a live thermal one.
- **The Telegram watch-end reason list** appears in both `shouldAwaitWatchEndPost` and `NotifIdlePoster.telegramBody`. The two must agree, or the wake hold is released at the wrong time around the send.
- **About 40 user-facing strings live in App files** outside the Copy module, where the copy tests can't check them for banned phrasing.

### Tests and build
- **No test reaches MenuBar, Hotkey or AppDelegate:** `Package.swift` excludes them.
- **The Discord inbound runtime is untested and can't be faked.** Other runtime paths without tests: `autoArmIfDue`, `noteMacDidWake`, `applyTelegramUpdates` and the secret setters' side effects.
- **Mac tests reach past the runtime's interface:** 172 `runtime.engine.*` mutations and 20 direct `finishPollTick` calls.
- **No test checks that the crash helper clears the hold.** A script confirmed that it does.
- **Missing Core tests:**
  - the rollback keeping "busy seen" and Auto-on state
  - decoding an unknown enum value
  - clock jumps
  - a single open flicker while the lid is confirmed closed, which restores hygiene immediately and re-applies it 250 ms later
- **About 60 Swift 6 concurrency warnings.** Each one is an error in Swift 6 mode. Examples: `GlobalHotkeyCenter.swift:48`, `DiscordInboundGatewayClient.swift:98, 258`, `TelegramInboundPoller.swift:153, 179`, `PowerHygieneCoordinator.swift:191`, `OpenCodeBridgeSocket.swift:29, 116`.
- **The AppIcon** uses one 1024×1024 PNG for every slot.
- **Two sources for the version.** `Info.plist` hard-codes `1.0.0` and `CFBundleVersion 1` with `GENERATE_INFOPLIST_FILE = NO`, so `MARKETING_VERSION` in `generate-xcodeproj.py` does nothing and the build number never changes.
- **Two copies of the privileged `grant.sh`.** They are identical today, but nothing checks that they stay so.
- **Files near the 600-line cap:**
  - `WatchRuntime.swift` 599
  - `PopoverController.swift` 576
  - `WatchEngine.swift` 458
  - `QuestionRelayCoordinator.swift` 453
  - `WatchRuntime+Poll.swift` 450

## Needs your decision

1. **B2:** should switching an armed watch to Agents keep the busy already seen this arm? Today it resets, so a switch made after agents went quiet never ends.
2. **R4:** should Agrypnos clear a `disablesleep` it didn't set? It can't tell its own leftover from another tool's. One option is to clear only when a marker file records that Agrypnos set it.
3. **Bot authorization:** commands (`/arm`, `/disarm`) are authorized by chat or channel only. Any member of a group or server channel can `/disarm` and sleep the Mac, while the saved user id gates only "Send answers".
4. **U8:** the thermal help string on the AGENTS.local Good list overstates the behavior. Which one changes, the spec or the copy?
5. **H11:** `HygieneRestore.shouldRampBack` ramps whenever the panel is below the capture, but the spec says "only while the panel is still at the floor". The tests show the current behavior is deliberate, so either the spec or the code should change.
6. **P8:** should servers started through a shell keep counting as busy?
7. **#2:** is classifying by executable path acceptable? It would change which processes count.

## Mac checks this review could not do
- **#3:** the keyboard backlight on other Apple-silicon models.
- **#5:** Discord across dark wakes.
- **#7:** `sleepnow` during a restart.
- **U2:** whether a ⌘C hotkey really takes over Copy system-wide.
- **U6:** the hotkey while the grant alert is open.
- **U9:** the popover after ⌘Tab.
- **U14:** section switching under Reduce Motion.
- **#10:** a Claude Code session killed while its question is on the bot.

## Suggested order
1. Fix first #1 (rollback) and #2 (`.app/` classification). Both are small Core changes with clear tests, and both decide whether the Mac sleeps or stays awake.
2. Fix first #4, #5 and N9 together, as one wake-miss rule. Fix #6 and #7 together, inside the sleep-verdict move (deepening #1).
3. Fix first #8 and #9 together with a visible "can't check agents" reason, then #10–#12 (hook liveness, non-blocking reads, hook path check at launch).
4. Keyboard backlight (#3). Either find the working control on Apple silicon, or hide the switch when the level can't be read and say so.
5. Everything else, opportunistically. Copy fixes (U3, U8, U15, README) are cheap and visible.

---

## Fix status (2026-12-10, same branch)

Fixed in 55 commits after this report, each with a test where the code can be tested outside a running app. After the fixes:
- 991 tests pass.
- Thread Sanitizer reports nothing.
- The 600-line check passes.
- The Debug and Release Xcode builds succeed.

`WatchRuntime.swift` is down to 485 lines and `PopoverController.swift` to 516.

### Decisions you made, and what they changed

| Decision | Change | Commit |
|---|---|---|
| B2: keep busy seen when switching to Agents | Every armed mode now walks busy signals. The switch keeps busy seen and runs the full wait from the switch. | `afa0b25` |
| R4: clear only Agrypnos's own hold | A preferences flag records that Agrypnos set the hold. The leftover check leaves any other hold alone. | `12eaa63`, `cf445e5` |
| Bot commands need the saved user id | Once a user id is saved, only that user's commands run. | `d99bf3b` |
| Thermal copy and spec | Help now reads "Heat turns Keep awake off. With the lid closed it also sleeps the Mac." The AGENTS.local Good line is updated to match. | `4af2b0e` |

### Fixed

| Finding | Commit |
|---|---|
| Fix first #1 rollback wipes busy seen | `c0d5460` |
| #2 `.app/` hides the CLI. Also P6 (path with a space) and P7 (CursorUIViewService) | `8e43f45` |
| #3 keyboard backlight on Apple silicon, through CoreBrightness | `17e6fb8` |
| #4 Telegram 100-update drain | `6aece7f` |
| #5 Discord dark-wake replay. Also N9 (stored wake-miss at launch) | `4c94021`, `e99494f` |
| #6 Sleep panel wakes a display it never slept | `bad7acf` |
| #7 sleepnow during logout or restart. Also R5 (quit restore) | `2c7669b` |
| #8 symlinked session folders, and #9 permanent unknown (future mtime, unreadable folder, depth) | `d728606` |
| #10 dead Claude hook, and #11 blocking hook reads | `ec02013` |
| #12 hook path and quoting. Also Q8 | `37b6356` |
| B3 and B4 preference decoding and crash | `4863a59` |
| B5 re-arm during the watch-end message | `f21fc65` |
| B7 / U5 hotkey labels follow the keyboard layout | `38dd79f` |
| B8 repeated failed-clear banners | `08a24fa` |
| B9 UPS before the internal battery | `cacd62f` |
| B10 / U12 sudoers username checks and the manual grant time-of-check gap | `657bae5` |
| R6 run-loop re-entry on timeout | `884d962` |
| R8 wake-restore flash | `3764fd2` |
| R10 Launch at login needs approval | `54b1721` |
| R11 grant script run from disk as root | `ee95614` |
| P2 agent session folders set through environment variables | `5b61c26` |
| P5 comma-decimal `ps` | `8e43f45` |
| N5 Discord fatal close codes and identify delay | `702106b` |
| N6 Codex alerts: mentions and length | `aa7d478` |
| N7 `/cmd@OtherBot` | `04e7fb8` |
| N8 Telegram poll errors | `5ef8429` |
| N10 banner semaphore on the main thread | `4bcd5f1` |
| Q4 late Mac answer ending as unanswered | `bce646d` |
| Q5 live-looking buttons after hand-back | `593341c` |
| Q6 OpenCode plugin reconnect loop | `8fd1bdb` |
| Q7 unforwardable Claude questions | `811209b` |
| Q10 two-second stall with no listener | `3bdda31` |
| Q11 settings merges dropping entries | `f0545a9` |
| Q12 OpenCode version caption | `c94d27a` |
| U1 custom minutes | `0a603bb`, `c31acc7` |
| U2 one-modifier shortcuts | `c576531` |
| U3 lid captions ignoring the Power switches | `4e1651d` |
| U4 VoiceOver names | `113501e` |
| U6 second grant prompt | `180fb1e` |
| U7 emptied secret field | `4934573` |
| U8 / U15 copy fixes | `4af2b0e` |
| U9 popover close paths | `c31acc7` |
| U10 sliders | `fe217f3` |
| U11 release scripts | `740a4c6` |
| U13 remap-failure hint | `5c69bfb` |
| U14 Reduce Motion resize | `4898e86` |
| Code health: room under the cap, Discord's injected secrets reader, duplicated hook writers, dead code and a stale secret, test preference files | `9303886`, `0208223`, `11f59ba`, `37b6356`, `cd6d0d1`, `21f831e` |

### Not fixed, and why

| Finding | Why |
|---|---|
| N3, N4: the `/disarm` reply races `sleepnow` and reports before the clear is verified | Fixing it means reordering the shared sleep path, which is opportunity #1 below. Doing that without a Mac check risks the Mac-proven sleep behavior. |
| B6: wall-clock timer, thermal minute and lid confirm | The engine takes `Date` everywhere. Moving to a monotonic clock touches every caller. Rare trigger. |
| R7: the grant prompt blocks the main thread for up to 300 s | Needs an async arm path. |
| R9: the crash helper isn't watched | A killed helper only matters if the app also crashes later. The new ownership flag clears Agrypnos's own leftover at the next launch. |
| P8: servers started through a shell count as busy | Matches the spec as written. |
| P9: other accounts' agents count | Filtering by user would also hide `sudo claude` runs. |
| P10: a cut-off `ps` table read as complete | Speculative. |
| Q7 for OpenCode | The plugin drops invalid questions in JavaScript before they reach the app. A notice there needs a protocol change. |
| Q9: hook installers ignore `CLAUDE_CONFIG_DIR`, `CODEX_HOME` and `XDG_CONFIG_HOME` | The installers run when you click, often with no agent running to read from. |
| Replayed Discord slash commands can't get "Missed while asleep." | Discord's 3-second limit. |
| The status item's accessibility title doesn't name How long | The tooltip, which macOS exposes as accessibility help, already does. |
| Architecture opportunities #1–#6, the unused `applyInbound` path, about 60 Swift 6 concurrency warnings, the version in two places, AppIcon sizes | Refactors with their own risk. Better as separate pieces of work. |

### Mac checks for these fixes
- **Keyboard backlight goes dark on lid close and comes back on open.** Apple silicon now uses CoreBrightness; the level reads on Mac16,12.
- **Sleep panel.** A watch end with the lid open no longer wakes an idle display. Lid open after a panel sleep still wakes it.
- **Restart, logout and quit.** No `sleepnow` while the system is restarting or logging out. A quit with the lid closed restores the floor before sleeping.
- **Popover:**
  - typed minutes are kept on Tab, on a Keep awake click, and on close;
  - ⌘Tab closes the popover;
  - sliders apply on release;
  - VoiceOver reads the switch names;
  - Reduce Motion resizes instantly;
  - Launch at login points to Login Items when approval is needed.
- **Shortcuts.** One-modifier shortcuts are refused. The label follows the keyboard layout, and you could check it on an AZERTY layout.
- **Bots:**
  - Telegram and Discord commands from another user are ignored once a user id is saved;
  - `/disarm@OtherBot` is ignored;
  - Discord stays offline through sleep and replies "Missed while asleep." after wake.
- **Grant install** from a fresh state, now that the script text is passed inline.
