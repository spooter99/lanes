# Working on Lanes (for agents and developers)

Lanes is a native macOS app (Swift, SwiftUI, SwiftTerm) that runs the official Claude Code CLI for several Claude accounts, one config folder (`CLAUDE_CONFIG_DIR`) per account. [PLAN.md](PLAN.md) is the approved design; its first section lists what changed while building. [README.md](README.md) is for people using Lanes.

## Hard rules

- **Only the official `claude` program.** Lanes starts it with the right folder and environment, and nothing more.
  - Never read, copy, store or reuse sign-in tokens: no Keychain reads, no `.credentials.json`, never the `sessions/*.key` files.
  - Never proxy or intercept Claude traffic, never automate claude.ai, and never embed claude.ai's sign-in in a Lanes web view.
  - Sign-in is Claude Code's own `claude auth login`, finished by the person in their browser.
- **No switching or pooling between accounts.** Never move work, sessions or conversations from one account to another, never add up usage across accounts, and never suggest "use your other account" when one hits a limit (Anthropic Usage Policy).
- **Never stop or change sessions Lanes didn't start.**
  - Folder writes (the CLAUDE.md block, links, the settings copy) happen only after `claude agents --json` has answered for the account in the last 30 seconds and shows no session started outside Lanes, unless the person clicked "Apply now". Settings files reload live in running sessions. `SessionGuard` holds this rule; a failed answer clears the last one.
  - Changing the main folder follows the same rule, account by account. Each `SharingState` records the main folder its items came from, and they're taken out before the new one is shared.
  - Sign-out and "remove and trash" refuse in the same situation.
- **Never write into `~/.claude`**, and never remove or trash it or the main folder. Only remove links Lanes recorded making.
- **Keep secrets out of code, logs, debug output, fixtures and commits:** emails, ids, tokens, MCP keys.
  - Debug aids never log or picture the sign-in terminal.
  - Fixtures taken from real output must be scrubbed.
- **Ask before deleting anything** that isn't Lanes' own throwaway test data.

## Layout

| Path | What's there |
|---|---|
| `Package.swift` | `LanesCore` (logic, no UI), `Lanes` (the SwiftUI app), `lanes-keeper` (C), `LanesCoreTests`, `LanesTests` (drives the app with a stand-in for Claude Code) |
| `Sources/LanesCore/Model` | `Account` (colour, folder, browser, sharing choices, name-follows-email), `Preferences`, `PaneLayout` (where several open conversations sit), `FuzzyMatch` (⌘K) |
| `Sources/LanesCore/Chat` | Claude Code's saved conversation read for the chat: `ChatTranscript` (records to items), `ChatItem`/`ChatRow` (what shows, in what order), `ChatTasks` (background work, to-dos, modes), `LiveText` (the reply under way), `ToolWords` (steps in plain words), `LineComment` (comments on changed lines, and the message they become), `ClaudeScreen` (what's read off Claude Code's own screen: its prompt, an answer on the side), `ChatMarkdown`, `CodeTokens` |
| `Sources/LanesCore/Claude` | Claude Code's own configuration: `ClaudeChoices` (what's chosen in Lanes, as `--settings` keys, and the same read back from a `settings.json`), `PermissionRule` (rules from plain words, checked, read back), `ClaudeSetup` (what an account's settings say, hooks), `ClaudeConnections` (MCP servers and plugins, `claude mcp`), `ClaudeFiles` (skills, instructions, notes). Readers keep names, never values |
| `Sources/LanesCore/Environment` | `EnvironmentPolicy` (what's left out and why), `ShellEnvironment` (clean login-shell capture), `LaunchEnvironment` (builder) |
| `Sources/LanesCore/CLI` | `ProcessRunner`, `ClaudeLocator`/`ClaudeVersion`, `AuthStatus` (`--json` and the `--text` plan line), `AgentSession` (`claude agents --json`), `ClaudeCommands` (documented arguments only) |
| `Sources/LanesCore/Sharing` | `ProjectKey` (realpath, git main folder), `ClaudeMdImport`, `EntryLinker`, `SettingsSync`, `MCPConfigBuilder`, `SharingCoordinator` (with `SharingState`: what Lanes put where) |
| `Sources/LanesCore/Sessions`, `Usage`, `Browser`, `Storage` | Session records, saved conversations and search inside them, sleep, schedules, worktrees, `Keeper`; the status-line report; Chrome profiles; paths, the private JSON store, `InstanceLock` (one copy of Lanes), `SafetyCopies` and `DraftBook` (what's written and not sent) |
| `Sources/lanes-keeper` | A small C program that owns a session's terminal, so the session can outlive Lanes. Tested by `Tests/keeper` |
| `Sources/Lanes/App` | `AppModel` (state and every action), `TerminalSession` (one program in one terminal), `Services` (browsers, notifications, power, login item) |
| `Sources/Lanes/Chat` | The chat: `ChatStore` (one conversation: reading, the reply being typed out, what's open beside it), `ChatView`/`ChatTimeline` (layout, staying at the newest message), `ChatRows`, `MarkdownView`/`ProseText`, `Composer`/`WritingBox`/`AddMenu`, `Drafts` (kept between launches), `Comments` (on changed lines), `MessageActions` (edit, go back, branch off, take back), `SideTalk` (⌘;), `ChatDetail` (how much shows, ⌃O), `UnderWay` (to-dos and tasks), `SidePanel` and its panes, `TerminalDrawer` (Claude Code's own screen over the chat) and `AppModel+Chat` (sending: everything is typed into the session's terminal) |
| `Sources/Lanes/Views` | Main window, `WindowChrome` (no title bar: the bars' level, dragging, their buttons), `SessionMenu` (a conversation's one menu), sidebar, `SessionDetails` and `PullRequest` (the cards on a conversation's bar), `Switcher` (⌃Tab), account page, tabs and terminal host, sheets, menu bar. `Theme.swift` holds the look (near-black or white, one clay accent, the Mac's own type, a serif only for greetings; purple as a choice) and the button styles; use its colours rather than system ones |
| `Sources/Lanes/Settings` | Settings, over the main window: `SettingsScreen` (the list, the search, the keys), `SettingsPart` (the parts), a file for each part, and `SettingsIndex` (every setting's words). Rows are made from the index, so add a new setting there first; the search goes to a row or a section's heading by its title (`Findable`). A new shortcut goes in `Shortcut.groups` (`KeyboardSettings`) too |
| `Sources/Lanes/Settings/Claude*` | Claude Code's parts of Settings, on `ClaudeParts` (whose settings they are, rows that say where a value comes from); their actions are in `AppModel+Claude` |
| `Sources/Lanes/Debug` | Test aids, off unless their variables are set (below) |
| `Support/bin` | `lanes-open-url` (each account's `BROWSER`), `lanes-statusline` (records usage, then runs the person's own status line) and `lanes-live-text` (a `MessageDisplay` hook: keeps the reply under way, so the chat shows it as it's written) |
| `scripts` | `build-app.sh` (one build per chip, joined with `lipo`), `make-dmg.sh` (and notarizing), `make-icon.swift`, `env.sh`, `demo/` (made-up accounts and a stand-in `claude`: `review.sh`) |

## Build, test, release

- `make test`, `make run`, `make preview`, `make dmg`. `make preview` builds `build/preview/Lanes Preview.app`, which runs beside the Lanes you use: its own app id and data, the accounts copied in once, and nothing written to accounts' folders or sign-ins (`AppPaths.previewOf`). Release builds go to `build/release/` so they never replace a copy you're running from `build/`.
- **Xcode:** this Mac's active developer tools are the Command Line Tools, which can't run Swift tests. `scripts/env.sh` points each build at `/Applications/Xcode.app` through `DEVELOPER_DIR`. Don't run `xcode-select -s`.
- **Universal builds:** building both chips in one `swift build` switches SwiftPM to Xcode's build system, which can't resolve SwiftTerm's build-info plugin. So `build-app.sh` builds each `--triple` and joins them with `lipo`.
- **SwiftTerm is pinned to 1.99.6.** Before changing it, check its open issues (#800 `file:line` links, #583 trackpad scrolling) and re-run the terminal checks below. Lanes uses its Core Graphics renderer, not Metal.
- **Opt-in tests that read real data (read-only):**
  - `LANES_TEST_SIGNED_IN_FOLDER=<folder> make test`: a signed-in account still reads as signed in with Lanes' environment.
  - `LANES_TEST_SHARE_REAL_SETTINGS=1 make test`: the main `settings.json`, copied with Lanes' code into a throwaway folder, passes `claude doctor`.
  - `LANES_TEST_BROWSERS_FOLDER=<folder>|standard make test`: the connected-browsers check answers for that account. It makes no model request and saves nothing.
- **Signing and notarizing for sharing.** These are the owner's steps. Only the team's Account Holder can make the certificate.
  1. In Keychain Access, use Certificate Assistant > Request a Certificate From a Certificate Authority, and save the request to disk.
  2. On developer.apple.com, go to Certificates > + > Developer ID Application. Upload the request, download the certificate and double-click it.
  3. On account.apple.com, create an app-specific password.
  4. `xcrun notarytool store-credentials lanes --apple-id <apple id> --team-id <team id>`, then paste the password. It goes into the Keychain.
  5. `SIGN_IDENTITY="Developer ID Application: <team name> (<team id>)" NOTARY_PROFILE=lanes make dmg`.
  6. Check with `spctl --assess --type execute -vv build/release/Lanes.app`, which should say "Notarized Developer ID".
  - Until then the DMG is signed ad hoc. Gatekeeper rejects it, and INSTALL.md explains "Open Anyway".

## Debug aids (all off by default)

`scripts/demo/review.sh` starts the app with them, made-up accounts and its window off screen: use it to try and picture anything without touching real sessions. Notifications go to `notifications.txt` beside its state file, not to macOS. `fresh --many` makes a home with about 110 conversations. A stand-in `gh` answers there too. The message "Now do everything" plays to-dos, background work and a reply written as it goes, and "Write at length" a long reply. `scripts/demo/stress.sh` changes everything at once for a minute, over eight long replies and 110 conversations (`DebugStress.swift`), and says whether Lanes is still there. It hasn't brought back the layout crash below, even with its old causes put back: passing says nothing about that one.

Start the built app with any of these, e.g. `open -n --env LANES_TEST_HOME=/tmp/h --env LANES_DEBUG_STATE_FILE=/tmp/s.json build/Lanes.app`:

- **`LANES_TEST_HOME`:** every path Lanes uses (its data, `~/.claude`, `~/.claude-accounts`) moves under this folder. Use it for any test that shouldn't touch real accounts. A test home with no `.local/bin/claude` shows the "Claude Code missing" first run.
- **`LANES_DEBUG_STATE_FILE`:** every 1.5 s Lanes writes its state as JSON, with emails reduced to their domain.
  - `LANES_DEBUG_TERMINAL_TEXT=1` adds `terminal-<name>.txt` for each terminal. Never the sign-in one.
- **`LANES_DEBUG_ACTION_FILE`:** Lanes runs actions from this file (see `DebugDriver.swift`):
  - `addAccount`, `removeAccount` (Remove from Lanes), `newSession`, `newTerminal account=… folder=… [name=…]` (as New session > Terminal), `newSessionPage [account=…] [earlier=1] [terminal=1]` (opens the New session page as the sidebar and menus do), `openShell` (one of Lanes' own shells, in the home folder), `signIn`;
  - `select`, `stop`, `restart`, `forget`, `type`, `openRemote`, `resume` (as the Resume button) and `resumeAll`;
  - `pref settingsSharing=1`, `pref mainFolder=<path>|standard`, `pref appearance=system|light|dark|glass|matrix`;
  - `fakeSignIn account=… [plan=…] [used5h=…] [used7d=…]` and `fakeActivity session=… state=working|permission|question|unseen|idle`, which show a test account as signed in with sample usage, or a conversation in a state, for pictures only;
  - `fakeBrowsers account=… [remote=1] [none=1]` shows sample connected browsers for an account (one on another computer with `remote=1`), for pictures only; `render` then draws the list as `render-browsers-<n>.png`;
  - `fakeElsewhere session=… [resumable=1]` shows a conversation as open in another program too, as `claude agents` reports the Claude app's, and with `resumable=1` offers it in the Resume bar, for pictures only;
  - `compose [session=…] [clear=1] [file=/path] [key=up|down|tab|return|escape] [usage=1] [text=…]` types in a conversation's writing box, or the New session page's (`usage=1` opens the ring's figures). `comment=3 [of=cart.ts] [text=…]` opens a comment on that changed line, or adds it; `back=2` and `branch=2` are the actions under the person's second message (`branch=0`: the whole conversation);
  - `select session=… [beside=1]` opens a conversation (beside the others: the grid);
  - `away window=closed|hidden|back`, for what Lanes does while nobody can see it;
  - `settings [part=general|look|…|none]`, which opens Settings over the main window (`none` closes it), and `settings account=…` one account's own; `window show=addAccount|editAccount|signIn [account=…]`, which opens that page in a window of its own for pictures (`window` alone closes it), and `press key=escape|return|up|down [with=command+control]`;
  - `remote [account=… link=… [name=…]]` opens Other computers, and saves a session's link there. Never open one: that shows on the person's screen;
  - `sidebar shown=0|1`, `fillPane session=…`, `ownWindow session=…`, `banner text=…`;
  - `click x= y= [n=2] [cmd=1]`, `drag x= y= dx= dy=`, `key code=`, `hit x= y=`, `windows` and `real` (`DebugMouse.swift`): the mouse and keys for a window nobody's at, what takes a click at a point, and `real.png`, the window as macOS itself draws it. Prefer `real` to the snapshots for anything near the top of the window: the snapshots leave out the title bar;
  - `arrange [by=account|project|none] [sort=lastActive|name] [running=0|1]`, `pin`, `unread` and `failed session=…`, `details`, `checks` and `rename session=…` (on its bar; `barClose`), `switcher step=1|finish=1|cancel=1`, `controlTab [n=2] [shift=1]` (the keys themselves), `saveMarkdown session=… to=/path`, `startChoices [folder=] [model=] [effort=] [mode=] [copy=fresh|head]` and `sidebarScroll at=0…1|measure=1`: `SessionsDebug.swift`;
  - `claudeScope [account=…]`: whose settings Claude Code's parts of Settings show (alone: all accounts);
  - `use label=… [item=…] [text=…]` presses what VoiceOver calls that, which works for buttons and switches while the window is at the back (`click` doesn't). `item=` chooses from the menu it opens, `text=` is written in the field. `page y=…` scrolls a page. Never press what opens another app or a file chooser: that shows on the person's screen;
  - `render`, which draws the main screens to `render-*.png` with ImageRenderer: the pages, the New session form, the sidebar (without its List) and the grid of open conversations, in light and dark. Mac switches, menus, pickers, text fields and terminals show as placeholders. Window snapshots draw the sidebar's list without the sidebar's background.
- **`LANES_DEBUG_SNAPSHOT_DIR`:** PNGs of windows (upside down) and the text of visible terminals. Windows showing a sheet are skipped.
- **`LANES_DEBUG_INPUT_FILE`:** key presses for the focused terminal (`key:shift+return`, `text:…`, `scroll:-3`).
- **`LANES_DEBUG_HOST_LOG_DIR`:** raw bytes the program sends, never for sign-ins. They're raw, so they can include what Claude Code prints about the account. Never commit them.
- While the state file, actions or snapshots are on, Lanes shows every email as "…@domain", in its windows and in the terminal text it saves (`Redaction`).

## What testing found (Claude Code 2.1.318, 4 Nov 2026)

- **Claude Code's settings through `--settings`** (`ClaudeChoices`):
  - It goes over the user, project and local files, and under an organization's. Lists (permission rules, folders, `deniedMcpServers`) add up instead, so what a file denies can't be allowed there. Keys marked "Global config" or "Managed" in the settings reference don't work there.
  - A resumed conversation keeps its own model and mode, whatever `--settings` says. Some variables (`ANTHROPIC_MODEL`, `CLAUDE_CODE_EFFORT_LEVEL`, …) win over it: `ClaudeSetup.deciding`.
  - `effortLevel` takes low to xhigh, not max. `attribution.commit` and `.pr` are texts, empty for none.
  - `disableAllHooks` would also stop Lanes' status line and `MessageDisplay` hook, so it isn't offered. There's no key that stops only the person's.
  - `deniedMcpServers` by name leaves a connection out. `/mcp`'s own per-project list (`disabledMcpServers`) is in `.claude.json`, which Lanes doesn't write.
- **`claude mcp`** (2.1.358):
  - `list` prints a line about checking, an empty one, then `name: command or address (HTTP) - ✔ state` for each, with exit code 0 even when one failed. The command can have dashes and keys in it: the state begins at the last ` - ` with a known word after it, and only the program's name is kept. In a folder the account hasn't trusted it says "Not checked" for commands, so Lanes runs it in one it has.
  - `add-json --scope user NAME -` reads the server from its input (2.1.327 or later). `add --header` and `-e` put keys on the command line, where `ps` shows them, so Lanes doesn't use it.
- **Keyboard:** Claude Code turns on the kitty keyboard protocol (flags 5). SwiftTerm sends Shift+Enter as `ESC[13;2u`.
- **Status:** Claude Code reports working, waiting and done through OSC 7501, which `TerminalSession.programStatus` shows.
- **First session in a new config folder:** Claude Code walks through its own first-run steps. These are the theme, the security notes, and trusting the folder, where the default is "No".
- **Claude in Chrome:** the first session that finds the extension asks once whether to use the browser.
  - The browsers connected to an account are known only to Claude Code (they come with the account; nothing on the Mac lists them). `claude --claude-in-chrome-mcp` (hidden) runs Claude in Chrome's tool server on its own, signed in as the account. Lanes sends it the MCP greeting and one `tools/call` of `list_connected_browsers` on stdin, and gets the list in 1–2 s: no model request, so it works when the account is out of usage, and it isn't a session (`claude agents` doesn't show it). The server quits when stdin closes, even before answering, so stdin stays open until the answer arrives (`ProcessRunner`'s `input` and `doneWhen`).
    - `claude -p --chrome --allowedTools mcp__claude-in-chrome__list_connected_browsers` also works, but it's a model request (about 6 s), so it fails on an account that's out of usage.
    - Don't call `select_browser` or `switch_browser` from Lanes: the choice is saved for the whole account (`chromeExtension.pairedDeviceId` in its `.claude.json`), so it would move every session of the account, the Claude app's too, to that browser.
  - The list gives each browser a `deviceId` and the extension's name ("Browser 1"). `isLocal` only means the same system as this computer, so another Mac looks local; `onThisComputer` is there only sometimes. Which Chrome profile a browser is isn't in the list, so the person says it once.
- **Ctrl+C on Claude Code's first-run screens** (the theme picker) doesn't quit it. To test what happens when it quits, end the test process instead.
- **What runs in a Lanes terminal:** `tcgetpgrp` on the terminal (`TerminalSession.foregroundJob`) gives the foreground program, and `proc_pidpath` its file: the native install runs `…/claude/versions/<version>` (`ForegroundProgram.isClaude`). SwiftTerm can start a new program in a terminal whose program ended (the shell after Claude Code), and soft reset doesn't clear Kitty keyboard flags, so Lanes sends explicit resets first.
- **The window's top:** the main and conversation windows have no title bar (`.windowStyle(.hiddenTitleBar)`). Don't give them an `NSToolbar`, and don't make the title bar see-through by hand: SwiftUI undoes it, so an opaque bar covers Lanes' own bars, and a toolbar takes every click in the top 38 points. `WindowChrome` puts the red, yellow and green buttons level with the bars, again each time macOS moves them.
- **Never animate `scrollTo` in the sidebar.** If the window changes size while a list is still scrolling by animation, macOS lays the window out again and again, then ends Lanes ("more Update Constraints in Window passes than there are views in the window").
- **The Glass look:** SwiftTerm draws a see-through terminal background with `backgroundOpacity`, and `translucentCellBackgrounds` makes programs' coloured cells match. The terminal's container must stay clear then, or the two tints add up. Window snapshots and ImageRenderer don't show the blur behind the window: check it on screen. `render` draws in the chosen theme, so Matrix shows there; window snapshots also leave out a terminal's default background.
- **Agents and workflows** (2.1.358): an agent's conversation is `<conversation>/subagents/agent-<id>.jsonl`, written as it goes, with `.meta.json` beside it (`toolUseId`: the call that started it). Its first lines can be older messages it was told about; the one with `brief` is its task, and it answers with the `SubagentHandback` tool (`StructuredOutput` in a workflow). A workflow's folder is `subagents/workflows/<run>` with a `journal.jsonl` (started, result); its phases are only in `workflows/scripts/<name>-<run>.js`, and `workflows/<run>.json` appears when it ends, with the sums. The line over the prompt (`✽ Herding… (8s · ↓ 512 tokens)`, `✻ Waiting for 2 background agents to finish`) is `WorkingLine`. OSC 7501 also reports each task under an `id`; the record without one is the session's own.
- **What it asks, on its screen** (2.1.358, checked with real sessions; the screens are in `ScreenQuestionTests`): a long line, what it's about, a command or change between dashed lines, the question, then `❯ 1. Yes` rows and a line of keys that ends the picture ("esc to cancel"). A number picks an answer at once, or ticks it when several can be; which number means "No" changes, so go by the words. In "Type something else" numbers are typed. Several answers end with a `Next` or `Submit` row; several questions have a bar of names and a last page to send them. Trusting a folder has no numbers: arrows and Return.
- **Typing into Claude Code from code:** text sent in one burst counts as a paste, so a following Enter must be sent separately. A question can come up between the two, and Enter would answer it: `pressReturn` looks again first, and sends one message at a time. After a backslash, Enter is only a new line, and Claude Code takes invisible characters out itself, sometimes holding the message back: `type` sees to both (`PromptText`). A file's name without quotes is read up to its last plain letter or digit, so `MessageFiles` quotes the others.
- **Remote Control:**
  - `--remote-control <name>` with `--session-id` works.
  - `--resume <id>` reconnects to the same claude.ai session.
  - The session's link comes from `sessions/<pid>.json` (`bridgeSessionId`, best effort).
- **Resuming from Claude Code's list:** `claude --resume` with no id shows the list. While it's open, `claude agents` already reports a temporary id with no transcript; after a pick it reports the picked conversation's own id (no fork). So Lanes keeps such a session only once `projects/<folder>/<id>.jsonl` exists (PLAN.md §4.9). Esc closes the list and Claude Code exits.
- **Conversation names:** Claude Code keeps them in the conversation's file as `custom-title` records (`/rename`, `--name`, or the Claude app's title) and `ai-title` records (its own title, written once it knows what the conversation is about). Its `/resume` list shows the same. `--name` writes a `custom-title`, so resuming a conversation with `--name` renames it everywhere, the Claude app included: Lanes passes `--name` only for a name the person typed. Lanes 0.9.3 and earlier passed the folder's name, so Lanes skips a `custom-title` equal to the record's folder name. `claude agents` reports a session's own name (`<folder>-xx` without one), not these titles.
- **The same conversation in two processes** (two panes, or Lanes and the Claude app) shows in `claude agents` as two rows with one `sessionId`; Lanes warns, since both write to it.
  - A conversation open only in the Claude app shows there too (an `interactive` row with the app's process). So before resuming, Lanes checks that list: Resume All, and resuming on launch, leave such a conversation out, and its Resume buttons stay greyed out until it's closed there (`SessionGuard.holding`).
  - Don't put `fixedSize(horizontal: false, vertical: true)` on wrapping text in the main window. SwiftUI measures the window's minimum size at a tiny width, so such text grows hundreds of points tall and pushes the whole window's content off its top edge. Use `lineLimit` instead.
- **Text as it's written:** the documented `MessageDisplay` hook (Claude Code 2.1.152 and later) hands over whole lines, so a paragraph at a time; `ChatStore` lets them out at a steady pace. Claude Code waits for the hook before it displays each piece: keep the script tiny. Hooks passed with `--settings` add to the person's own. Its `message_id` isn't the one in the conversation's file, so the two are matched by their words.
- **Background tasks:** a step's result has `backgroundTaskId` and `backgroundOutputPath` (commands), `isAsync` and `agentId` (helpers) or `taskId` and `transcriptDir` (workflows). They end with a `<task-notification>` in a `queue-operation`, an attachment or a user record. A helper's own conversation is `<conversation>/subagents/agent-<id>.jsonl`. To-do tools are there only for some models.
- **Modes:** the last line of the screen names the mode ("⏵⏵ auto mode on"), and Shift-Tab (`ESC[Z`) goes to the next: manual, accept edits, plan, auto. In a permission question Shift-Tab is an answer, so Lanes sends it only while that line is on the screen (`setMode`).
- **The prompt on the screen (2.1.358):** `❯`, a hard space, then what's typed, between two lines of `─`. An example or a suggested next message stands in the same place in faint text, and the two can't be told apart, so Lanes doesn't offer suggestions. Messages said before have an ordinary space after `❯`. Before Lanes types, it empties a prompt that has something in it (Control-U, a line at a time): `/rewind` puts the message it went back to there, and the two would go as one.
- **A question on the side (`/btw`, 2.1.358):** a full-width line of `▔`, `  /btw question`, the answer four spaces in, then `c to copy · f to fork · esc to close`. Escape closes it, and letters are keys while it's up, so messages wait (`keysTaken`). A long answer scrolls: then the terminal's card shows it.
- **Branches:** `claude --resume OLD --fork-session --session-id NEW` writes the whole conversation to `NEW.jsonl` and leaves the old file alone.
- **Usage:** the status line gets `rate_limits` only after the session's first request, and only the windows that apply (for example only `seven_day`). Lanes keeps the last values per account in `usage.json`.
- **Plan name:** `claude auth status --json` says `subscriptionType: "max"` where `--text` says "Claude Ultra account". Lanes shows the `--text` name.
- **Paths:** Claude Code uses real paths (`/private/tmp/…`). Foundation's `resolvingSymlinksInPath` and standardising drop `/private`, so use `ProjectKey.realPath` and `EntryLinker.canonicalPath`.
- **Shared memory:** a session writing memory through `autoMemoryDirectory` lands in the main folder. A linked memory folder would not work: Claude Code refuses to write into linked folders.
- **Sign-in status:** without `USER` in the environment, Claude Code can't find the Keychain sign-in.

## Sources

- Anthropic's Claude Code docs: https://code.claude.com/docs/ (index: `/docs/llms.txt`). The pages Lanes depends on are listed at the end of PLAN.md.
- PLAN.md §4.9 lists the few undocumented things Lanes relies on, and the fallback for each.
