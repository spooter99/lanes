# Lanes: several Claude accounts on one Mac

**Plan for v1, written and approved on 4 November 2026, then built.** "Lanes" is the name (decision 1). An independent Opus review checked this plan, and its findings are fixed below.

**Since 0.11 (December 2026), at the owner's request:**
- Conversations open as a chat (`Sources/Lanes/Chat`). It isn't a second Claude: Claude Code runs underneath as before, in its own terminal, one key away. The chat shows the conversation from the file Claude Code saves, plus the reply under way from its documented `MessageDisplay` hook, and types what's written into that terminal. Questions and permissions come up over the writing box with buttons, read from Claude Code's own screen (`ScreenQuestion`): a click presses the key that answers there, and only after looking again that it's still the same question. Anything Lanes can't read for certain shows Claude Code's screen itself.
- To-dos, background commands, helpers and workflows show beside the chat; the mode, the model and the effort are under the writing box.
- What Claude makes (pages, documents, pictures, code) opens beside the conversation.
- "Needs you" across accounts, ⌘K, every saved conversation, search inside them (off unless turned on), scheduled sessions, separate copies of a project (git worktrees).
- Claude Code's own configuration is in Lanes' Settings (`Sources/LanesCore/Claude`, `Sources/Lanes/Settings/Claude*`). The person's choices are Lanes' (`ClaudeChoices`: for every account in `Preferences.claude`, for one in `Account.claude`, whose choices win one by one) and reach sessions through the documented `--settings`. No `settings.json` is written. What the accounts' files say is only read, and shown where nothing is chosen. Connections are added and removed by the official `claude mcp` commands, when clicked.
- Other computers: an account's sessions elsewhere open on claude.ai as that account, and links to them can be kept. Claude Code's `/list-agents` names them but gives no link, and only from a session that's itself connected, which would leave one more session in the person's list each time; so Lanes doesn't list them itself.
- Quiet conversations sleep. Only one copy of Lanes runs. Lanes' own lists have daily copies.
- Sessions can outlive Lanes (`lanes-keeper`), off by default until macOS's folder permissions are proven with it.

**About being public:**
- **Anthropic's rules** (code.claude.com/docs/en/legal-and-compliance, read 25 December 2026). They allow running the unmodified Claude Code in a product when each person signs in themselves, through Anthropic's own flow, and nobody resells or stands in between. Lanes keeps to that. Three things to settle, ideally by asking Anthropic:
  - Offering such a product "requires agreeing to our Commercial Terms of Service".
  - A product may not "remove, disable, or restrict any authentication method". Lanes leaves API keys out of its sessions, so that each uses its account's sign-in (§4.2). A public version should let an account use an API key instead.
  - It may not look as if Anthropic made or endorsed it. The name and the README are clear about that; the default colours are very close to Claude's. The icon is Lanes' own since 0.12: four lanes turning round one bright window (0.11's was Claude's mark on black; `scripts/make-icon.swift` still draws it and the one before). Claude Code's sign of work in a chat is Claude's mark (`ClaudeSpark`), and each maker's mark says which agent is at work (`MakerMark`). They're their owners' trademarks, and the licence doesn't cover them (docs/LICENCES.md).
- **The name:** another app is already called Lanes.
- **The licence:** MIT, since 0.11.2. Still open: the certificate for signing (AGENTS.md).

**Changes made while building, at the owner's request or after testing:**
- Accounts are named after the email they're signed in with (switchable per account).
- "New Chrome Profile for This Account" gives an account its own Chrome in one click (instead of a browser built into Lanes, which Anthropic's rules and Google's sign-in rule out).
- The plan name is read the way Claude Code shows it (for example "Ultra").
- Settings sharing is on: Lanes' check against Claude Code passed.
- Resuming after a quit is offered; it's automatic only if ticked. Either way, a conversation that's open somewhere else by then (Terminal, the Claude app) is left out, and its Resume button waits until it's closed there.
- The sidebar shows how much of each account's 5-hour and weekly limits is left.
- "Resume Earlier Conversation…" continues an account's earlier conversation, picked from Claude Code's own list.
- The window works like the Claude app: a sidebar of conversations under each account (named by Claude Code, renamable, with working / needs you / finished unseen marks), a global New session page, no tabs, and up to eight terminals side by side.
- A conversation's header shows the Chrome browsers connected to its account (Claude in Chrome), from Claude in Chrome's own tool server, which makes no model request (§4.9). The person names them, says which profile on this Mac each is (a click then opens it; the account's own profiles are offered first), or that it's on another computer (shown blue). Kept per account in `accounts.json` (`browserLabels`, by the extension's device id).
- New session has a Claude | Terminal switch (Claude by default). A terminal opens in a folder for an account and is kept like a conversation (in `sessions.json`, with `kind: terminal`): listed under its account, stopped and restarted there, and offered again after a quit as a new shell in the same folder. It replaces the account's home-folder terminal.
- When Claude Code quits by itself in a conversation's pane (Ctrl+C, `/exit`), a login shell takes over the same terminal, in its folder with the account's environment; Resume stops that shell and continues the conversation. Not when Lanes stopped it, or when a resume failed. Since 0.11, only when the pane shows its terminal: a chat stays the chat, with what was waiting to go back in its box, and writing to it carries on. Claude Code run by hand in one of Lanes' terminals is noticed (the terminal's foreground program, once a second) and shown as a Claude session; in a conversation's shell, its conversation becomes the pane's once it has a transcript. It still counts as a session started outside Lanes for folder writes.
- The sidebar shows each account's 7 most recent conversations and terminals, plus any running, open or finished unseen, with Show more for the rest.
- Settings > Look picks one theme for the app and its terminals (which follow it live, the Mac's light or dark included): Match the Mac, Light, Dark, Glass or Matrix (green on black, with a green accent; other terminal colours stay apart so diffs read). It replaced the terminal's own Colours choice. Glass puts a behind-window blur (`NSVisualEffectView`) under the main and conversation windows, makes Lanes' surfaces see-through tints over it, and turns on SwiftTerm's `backgroundOpacity` (with `translucentCellBackgrounds`) for every terminal, at once.
- After the final review:
  - Lists in the settings, such as permission rules, are combined, not replaced, so an account keeps its own deny rules.
  - Changing the main folder updates each account only once that's safe, like any other folder write.
  - Lanes acts on an account only after a recent answer from `claude agents`.

## In short

Lanes is a Mac app that runs Claude Code for each of your Claude accounts side by side, each in its own colour.

- Every account keeps its own sign-in, history and sessions.
- Every session is a normal Claude Code session, exactly like typing `claude` in Terminal.
- Remote Control is on, so you can also use any session from claude.ai/code, in that account's browser.
- You choose what the accounts share (memory, instructions, skills, settings, MCP servers), so they act as one Claude.
- It never moves work from one account to another, and it never touches sign-in tokens.

## Who it's for

- **Developers:**
  - Each session is a real Claude Code terminal, shown as a tab or in its own window, in its account's colour.
  - You can run as many as you like at once, across accounts and folders.
  - Each account also gets a plain terminal tab where `claude` and its commands use that account.
- **People who don't use a terminal:**
  - Lanes' own screens are point and click: add an account, sign in, pick a folder, start or stop a session, see which ones are busy.
  - For the conversation itself, the friendly chat view is claude.ai/code, or the Claude phone app. Each session opens there in one click, in that account's browser.
- **Why v1 had no chat screen of its own:** it would no longer have been exactly Claude Code, and an app that talks to Claude itself must use API keys. Since 0.11 the chat is a view of the Claude Code that runs underneath, and never talks to Claude itself (see the top of this page).
- **"Remote" in v1** means Remote Control: the sessions run on this Mac, and you reach them from anywhere through claude.ai/code. Connecting to other computers over SSH isn't in v1.

## Compared with the Claude app

Lanes runs Claude Code in a terminal, so each account gets what Claude Code in a terminal has. That isn't quite everything you use in the Claude app.

| Each account has | The Claude app has, but a Lanes session doesn't |
|---|---|
| MCP servers, plugins, skills, hooks, subagents, agent teams | The built-in browser pane, and the preview, diff and PR panes |
| Claude in Chrome (§4.7) and computer use | Attaching files with a button. In a terminal you drop a file in, or paste an image |
| Remote Control: claude.ai/code and the phone app | Scheduled tasks. The CLI has cron jobs and Anthropic's cloud routines instead |
| Every permission mode, slash command and `/usage` | The connectors and plugin screens. In Lanes you use `/mcp` and `/plugin` |
| Your claude.ai connectors (Gmail, Drive and so on) for that account | Dispatch |

Anthropic's Desktop docs have the full comparison table. The Claude app keeps working as it does today, for account 1, beside Lanes.

---

## Your decisions

My recommendation comes first in each row. A reply like "approved" or "approved, but 6B" is enough.

| # | Decision | Recommended | Other options |
|---|---|---|---|
| 1 | App name | **Lanes**: each account in its own lane | **Hues**, **Desks**, or a name of your own. It must not contain "Claude", because Anthropic's terms say a product name mustn't suggest Anthropic made it |
| 2 | How sessions run (§4.4) | **Normal Claude Code sessions inside Lanes.** Lanes stays in the menu bar when you close its window, so they keep running | **B.** Claude Code's background sessions. They survive quitting Lanes, but they behave differently: they edit in a separate copy of the project and commit and push on their own. **C.** A separate keeper program, later if needed |
| 3 | Account 1's folder (§4.1) | **A new folder, `~/.claude-accounts/account-1`.** You sign in once, in Chrome. Plain `claude` and the Claude app stay as they are. With sharing on, account 1's sessions read and write the brain in `~/.claude`, as the Claude app's do. One catch: VS Code's `/ide` link then works in no Lanes account (§4.7) | **B.** `~/.claude` itself. That signs plain `claude` in Terminal in to account 1 and changes `~/.claude`, and I'd first have to check the Claude app isn't affected |
| 4 | Account 2's folder | **Adopt `~/.claude-account2`.** It's already signed in and keeps its history. While your Terminal session runs in it, Lanes changes nothing in it unless you click "Apply now". Your `.command` file keeps working | **B.** A new folder: you sign in again and start with no history |
| 5 | What accounts share (§4.6) | **From `~/.claude`, for every account: project memory, instructions, skills, agents and commands, and MCP servers. Settings too, once my test of settings sharing passes (I'll show you the result first).** Shared settings put account 2 in auto mode with Opus 1M, as your main settings do | **B.** Choose item by item, per account. You can change this at any time in the app |
| 6 | Browsers (§4.3, §4.7) | **Start with today's: Chrome for account 1, Safari for account 2.** Before browser control is switched on, I test on this Mac that Claude in Chrome works with two Chrome profiles, and that the Claude app's own Chrome link still works. You then decide whether account 2 moves to a Chrome profile. Safari can't be controlled. I'll ask before Claude Code first adds its link file to Chrome | **B.** Never use browser control in account 2 |
| 7 | Signing for other people (§6) | **Sign and notarize with your developer team.** It needs the team's Account Holder and an active membership, with no new cost. App ID: `com.jtttsolutions.lanes`, unless your team uses another domain | **B.** Unsigned. They have to click "Open Anyway" after every update, and macOS forgets the app's privacy permissions each time |
| 8 | Commits | **May I make the first commit (this plan), then commit each finished step on `main`?** Nothing is pushed, and no GitHub repo is created | Wait until v1 is done |

---

## 1. What v1 does

### Accounts
- Add, rename, recolour and remove accounts. You pick each account's colour from nine. That colour marks:
  - its row in the sidebar;
  - its sessions' tabs and windows;
  - its entries in the menu bar;
  - its notifications.
- When you add an account, you choose its folder:
  - a new folder (recommended);
  - a folder that already exists, such as `~/.claude-account2`;
  - the default folder that plain `claude` uses (`~/.claude`).
- **Remove** has two levels:
  - "Remove from Lanes" keeps the folder and the sign-in.
  - "Remove and sign out" signs the account out and moves its folder to the Trash, after you confirm. Nothing is ever deleted outright.
  - Lanes first waits for the account's sessions to end. If signing out fails, the folder stays.
  - It isn't offered for `~/.claude`, for the main folder the others share from, or while a session Lanes didn't start runs in that account.
- The add screen says to add only your own accounts. Anthropic's Consumer Terms don't allow letting anyone else use one.

### Sign-in
- **Sign in** runs Claude Code's own `claude auth login`.
  - The sign-in page opens in the browser you picked for that account.
  - It opens with the account's email already filled in, if you gave one, so the wrong account is less likely.
- You sign in and click Authorize. Lanes never sees your password, codes or tokens.
- If the page shows a code instead of finishing by itself, paste it into the small terminal that Lanes shows. That terminal is Claude Code itself.

### State at a glance
- **Each account** shows:
  - whether it's signed in, and as which email;
  - its plan (Pro, Max and so on);
  - when its sign-in expires, if that's soon;
  - how much of its 5-hour and weekly limits is used, and when they reset;
  - its running sessions.
- **Each session** shows:
  - whether it's working, waiting for you (you get a notification), or idle;
  - its folder;
  - whether Remote Control is on.
- **A warning** appears if something would make an account use a different kind of sign-in, for example an API key in its settings. Remote Control doesn't work with those.

### Sessions
- **New session:** pick the account, a folder and a name.
  - Lanes starts `claude --remote-control "<name>"` in that folder, for that account.
  - The session then shows up on claude.ai/code for that account.
- **Open it in Lanes.** This is a full terminal, with everything Claude Code shows: scrolling, mouse, clickable links, image paste and dropped files.
- **Open on claude.ai.** This opens the session in that account's browser.
- **Stop** and **Restart.** Restart continues the same conversation.
- **Closing the window doesn't stop anything.** Lanes keeps running in the menu bar.
- **Quitting Lanes asks first.** It then stops the sessions. Claude Code saves their conversations, and Lanes offers to resume them next time it opens. If you tick that option, it resumes them automatically.
- **Sessions you started elsewhere** show under their account as "started elsewhere", and Lanes leaves them alone. Today's account-2 session in Terminal is one. They have no Stop button.
- **If Claude Code moves a session to its background service**, Lanes still lists it under its account and opens it there. Pressing ← on an empty prompt, `/bg` or `/fork` does that.
- **Options:**
  - "Open Lanes at login".
  - "Keep the Mac awake while sessions are working". Remote Control needs the Mac awake.

### A terminal for each account
- **New session > Terminal** (or New Terminal… on the account) opens a normal shell in the folder you pick, in the account's colour. It's listed under the account like a conversation, and comes back after a quit as a new shell in the same folder.
- In it, `claude` and its commands use that account:
  - its folder and its browser are set;
  - the settings that would point Claude Code at another sign-in are removed.
- It's handy for `claude mcp`, `git`, or running `claude` with your own options. You can open as many as you like.
- **One limit:** a shell runs your own start-up file (`~/.zshrc`) when it opens. If that file sets an API key itself, the key comes back in that terminal. Lanes checks for this and warns you.

### Same brain
- You choose what each account shares with your main folder, item by item (§4.6).

### Ready for other people
- Nothing in it is tied to this Mac or to you.
- It finds Claude Code, or shows how to install it.
- It comes as a signed DMG with a one-page install guide.

## 2. Not in v1, by design

- **No switching or pooling between accounts.** Lanes never moves work, sessions or conversations to another account when one hits its limit, and it doesn't add up usage across accounts.
  - Anthropic's Usage Policy forbids getting around limits built into its products, and using several accounts to get around its guardrails.
  - Moving a task that hit its limit over to another account yourself is exactly what that rule covers. So Lanes never suggests another account.
  - When an account hits its limit, Lanes shows Anthropic's own options:
    - usage credits (`/usage-credits`, or Settings > Usage on claude.ai, billed at API rates);
    - a bigger plan;
    - switching model, which helps only when the limit is for one model family, such as Opus;
    - waiting for the reset. In the terminal, Claude Code offers to continue by itself after the reset. When you're working from claude.ai, it doesn't start that wait on its own, so type `/rate-limit-options` in the session.
- **Only the official Claude Code program.** Each account runs its own copy of `claude`, each with its own folder.
  - Lanes never reads, copies or reuses sign-in tokens.
  - It never sits between Claude Code and Anthropic.
  - It never automates claude.ai.
- **Your own accounts only.** Everyone uses Lanes with their own accounts.

**Later, not v1:**
- Lanes updating itself.
- VS Code's `/ide` link for accounts that don't use the default folder (§4.7).
- A keeper that keeps sessions alive while Lanes is quit (decision 2C).
- Moving skills an account creates into the main folder.

## 3. What I checked on this Mac (4 Nov)

Read-only. Nothing in your setup was changed, and the account-2 session wasn't touched.

- **Claude Code** is 2.1.318, at `~/.local/bin/claude`. It updated itself today; the running account-2 session is still on 2.1.316.
- **`claude auth status --json`** works for both states:
  - Signed in (account 2): `loggedIn`, `authMethod: "claude.ai"`, `email`, `subscriptionType: "max"` and `loginExpiresAt`.
  - Signed out: `loggedIn: false`, and the command exits with an error code.
- **Claude Code needs the `USER` setting to find a sign-in in the Keychain.** Without it, signed-in account 2 reads as signed out.
- **Plain `claude` (`~/.claude`) is not signed in.** The Claude app signs in its own way. So account 1 needs one sign-in for Lanes.
- **The sign-in link goes to whichever browser the `BROWSER` setting names.** I tested this with a stand-in "browser" that only recorded the link, including from a path with spaces in it. `--email` fills in the address. No sign-in happened. The docs mention `BROWSER` only for Windows, so on the Mac this is tested but not promised.
- **`claude agents --json`** lists only that account's sessions, with each session's state (busy or idle) and conversation id. Anthropic documents it as the supported way to read this.
- **`claude --bg` refuses a folder that hasn't been trusted yet.**
- **Folders and memory:**
  - Claude Code names each project folder by turning every character that isn't a letter or digit into `-`. That matches all 32 project folders here.
  - Memory lives under the repository's main folder; git worktrees have none of their own.
- **What Anthropic's docs say about links and settings:**
  - Claude Code refuses to write through a linked file or into a linked folder.
  - Settings files reload while a session runs.
  - The `autoMemoryDirectory` setting moves one session's memory folder.
  - Status lines receive the 5-hour and weekly usage and reset times.
- **The current Chrome setup:**
  - The Claude app holds Chrome's link to the Claude extension.
  - Claude Code has set up its own link for Edge, Brave, Arc and Chromium.
  - Chrome has one profile.
- **Building:** Xcode 26.6 is installed. Your Mac's active developer tools are the Command Line Tools, so I point builds at Xcode one command at a time and don't change that setting.
- **Signing:** there's no Developer ID certificate on this Mac yet.
- **Existing tools:**
  - Nothing already does what v1 does. The open-source ones are command-line switchers, and several of them copy sign-in tokens, which we can't do.
  - The closest is `claude-account` (MIT). It also uses one folder per account. Its README says that since Claude Code 2.1.144, each folder has its own Keychain entry.

## 4. How it works

### 4.1 Each account is a folder
- **This is Anthropic's documented way to run several accounts:** give each one its own config folder (the `CLAUDE_CONFIG_DIR` setting).
  - Each folder has its own sign-in, with its own Keychain entry. It also has its own settings, history and sessions.
- **Lanes keeps its list of accounts** in `~/Library/Application Support/Lanes/accounts.json`: name, colour, folder, browser and sharing choices. It holds no secrets.
- **New accounts** get a folder under `~/.claude-accounts/`.
- **Existing folders** can be adopted as they are.
- **The default folder** (`~/.claude`) can also be an account. Lanes then starts it the way Terminal does, with no `CLAUDE_CONFIG_DIR`, so it uses the same sign-in.

### 4.2 A clean start for every session
- **Some settings that a program receives when it starts override a folder's sign-in.** These are environment variables such as `ANTHROPIC_API_KEY`, `ANTHROPIC_BASE_URL` and `CLAUDE_CODE_OAUTH_TOKEN`.
  - Programs started from the Claude app receive several of them, and some shell profiles set more.
  - Started with them, Claude Code may use the wrong account, and Remote Control stops working.
  - Two more, `DISABLE_GROWTHBOOK` and `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`, turn Remote Control off.
- **Lanes builds each session's start-up settings itself:**
  1. A short list it always passes: `HOME`, `USER` (the Keychain needs it), `LOGNAME`, `SHELL`, `TMPDIR`, `SSH_AUTH_SOCK`, and a UTF-8 `LANG`.
  2. What your shell's start-up files set, read once in a fresh shell. That gives the same `PATH`, nvm, Homebrew and proxies as a new Terminal window, which MCP servers run through `npx` need. Nothing leaks in from wherever Lanes itself was started, such as the Claude app's terminal.
  3. A named list it leaves out:
     - everything that changes which sign-in or server Claude Code uses;
     - Claude Code's own per-session variables;
     - the two that turn Remote Control off.
  4. The account's folder and its browser script.
- **You can see what was left out, and let one through.** The account page lists what Lanes left out, and you can let a variable through for one account. One example is your own `ANTHROPIC_API_KEY` for scripts that Claude runs; Claude Code then asks once whether to use it for sign-in.
- **It checks each account's sign-in method:**
  - It reads `claude auth status` with the same settings. Anything other than a claude.ai sign-in shows a warning.
  - It checks the account's settings for an `apiKeyHelper`, or an `env` block that sets those variables.
- **A test proves a signed-in account still reads as signed in** with Lanes' settings.

### 4.3 Sign-in in each account's browser
- **Lanes points each account's `BROWSER` setting at a tiny script inside Lanes.** The script opens links in that account's browser, and in its Chrome profile if you chose one.
- **Everything the account opens goes there:**
  - the first sign-in;
  - signing in again later (`/login`);
  - sign-ins for MCP servers;
  - links you click in its terminal.
- **The sign-in itself is Claude Code's own flow.** Lanes only decides which browser shows it.
- **If the page doesn't open,** Claude Code also prints the link in the sign-in box. Clicking it opens it in the account's browser.

### 4.4 Sessions and the window (decision 2)
- **Recommended:**
  - Each session is a normal `claude` process that Lanes starts in a terminal it owns, exactly as Terminal.app does.
  - Lanes keeps running in the menu bar when its windows close, and tells macOS not to pause it, so sessions never stall.
- **When sessions stop:** quitting Lanes, a crash or restarting the Mac stops them.
  - Claude Code saves each conversation.
  - Lanes lists what was running and resumes it with `claude --resume <id>`, by itself if you tick that option.
  - With "Open Lanes at login" ticked, a Mac restart brings them back too.
- **Why not Claude Code's own background sessions (`claude --bg`)?** They do survive quitting Lanes. But Anthropic's docs say they behave differently from a normal session:
  - They move into a separate git copy (a worktree) before editing, and commit and push their own branch by themselves.
  - Unless pinned, they're stopped after about an hour of waiting. Remote Control is then off until you reply.
  - They don't offer to continue after a usage limit.
  - Remote Control for them isn't documented.
  - You asked for it to work exactly like Claude, so I don't recommend them for v1.
- **If you move a session to the background yourself** (← on an empty prompt, `/bg`), Lanes follows it there. It's then a background session, with those differences.
- **Later, if quitting Lanes turns out to be a nuisance:** a small keeper program, like the one iTerm2 uses, would let sessions survive it.

### 4.5 State at a glance
- **Sign-in and plan:** Lanes runs `claude auth status --json` for each account. It does so when Lanes opens, after a sign-in, and every 10 minutes.
- **Sessions:** it runs `claude agents --json` for each account: every few seconds for what's on screen, less often for the rest, and hardly while nobody sees Lanes.
  - Lanes gives each new session its conversation id with `--session-id`.
  - It updates the id from that list, because `/clear` starts a new one.
- **Usage and limits:** Claude Code gives status lines the 5-hour and weekly usage and their reset times (documented).
  - Lanes adds a small status-line step to the sessions it starts, which records those numbers.
  - If you have a status line of your own, the step runs it, so you still see yours.
- **The claude.ai link of a session**, in order of preference:
  1. from Claude Code's session file, which isn't documented, so it's best effort;
  2. from the link Claude Code shows in its terminal;
  3. otherwise it opens claude.ai/code, where the session is listed by its name.

  Lanes reads the link again after each restart.

### 4.6 Same brain (decision 5)
- **One source: `~/.claude`.** That's the Claude app's folder, and where your skills and memory live today.
- **What Lanes itself changes in `~/.claude`:** nothing, apart from one thing. When a project has no memory folder there yet, Lanes creates an empty one.
- **But the other accounts' sessions do write there:** memory, and edits to shared skills and instructions, the same way the Claude app's sessions do.
- **Lanes only changes an account's folder when that's safe:**
  - Only when no session that Lanes didn't start is running in it, unless you click "Apply now". Settings reload while a session runs, so that matters.
  - Changes reach Lanes' own sessions when they next start.
- **Turning an item off removes only what Lanes added.**

| Item | How Lanes shares it | Notes |
|---|---|---|
| Project memory | Each session Lanes starts gets Claude Code's documented `autoMemoryDirectory` setting, pointing at that project's memory folder in `~/.claude`. No links | Claude Code refuses to write into a linked folder, so your hand-made link may stop account 2 from saving memories in sessions started outside Lanes, such as your `.command` one. Lanes leaves the link alone unless you ask |
| Instructions (`CLAUDE.md`) | Adds one import line, `@~/.claude/CLAUDE.md`, to the account's own `CLAUDE.md` | Documented. The account can still have its own lines. You have no `~/.claude/CLAUDE.md` yet; it's picked up when you create one |
| Rules (`rules/`) | One link per rule file | Rule links are documented |
| Skills | One link per skill | Skill links are documented. If Claude edits a shared skill, Claude Code writes to the real file in `~/.claude`. Skills that claude.ai syncs into each account (`skills/synced`) are never shared |
| Agents, commands, output styles | One link per file | Not documented, so I test them first. If they don't work, Lanes copies them at session start instead |
| Settings, keybindings | Copied one way, from `~/.claude` into the account, each time a session starts. The account's own extra entries are kept | Not a link, because Claude Code won't save settings through one. A change made inside an account lasts until the next start, unless the main settings set the same thing. I test this first |
| MCP servers | Each session gets your servers through Claude Code's `--mcp-config` option. In a folder where you added servers for that folder only, those come too | First I check whether Claude Code can read them straight from `~/.claude.json`. If it can't, Lanes keeps a private copy that only your user can read; one of your four servers has a key in its settings. Servers that need their own sign-in, which is most web ones, ask once per account, in that account's browser. Lanes never copies those sign-ins |
| Plugins | Follow from the shared settings: Claude Code installs the same plugins in each account | They appear once the account's first session has started (`/reload-plugins`) |

- **Never shared:**
  - sign-ins;
  - conversations and session history (sharing those would move work between accounts);
  - claude.ai connectors such as Gmail and Drive. These belong to each Claude account; you add them on claude.ai in that account's browser.
  - `~/.claude.json`, which Lanes only ever reads.
- **If an account already has its own version of an item:**
  - Its own skills, agents, commands and rules stay, and Lanes lists them ("Kept this account's own: …").
  - Its own keybindings stay.
  - For settings, the main folder's values win for the keys it has, and its lists (such as permission rules) are added to the account's. The account's own keys and list entries stay.
  - The first time Lanes changes an account's settings or keybindings, it keeps a copy in that account's `.lanes-backup` folder.
- **Lanes never writes into `~/.claude`,** whichever folder is the main one.
- **Lanes only removes links it made itself.** Links you made by hand stay.
- **Changing the main folder** takes out what was shared from the old one first. Each account follows once no session Lanes didn't start is running in it, the same rule as any other change to its folder.

### 4.7 Browser control and MCP (your message)
- **Claude in Chrome needs one browser profile per account.** Anthropic's docs say the extension only connects to sessions of the account and organisation it's signed in to.
  - So each account needs a browser where the extension is signed in to that same account.
  - One Chrome profile per account is the clean way to do it. Edge works too, and Claude Code also detects Brave and Arc. Safari doesn't.
  - The browser has to be open for Claude to use it.
- **What I test before you rely on it (decision 6):**
  - Two Chrome profiles, each controlled only by its own account.
  - The Claude app's Chrome link still working.
  - Turning it on makes Claude Code add its own link file to Chrome's settings folder, so I ask you before the first time.
- **What Lanes does:**
  - It starts sessions with `--chrome` when "Browser control" is ticked for the account.
  - The account's page shows a short checklist: is the extension installed in that profile, and is it signed in to this account?
- **Browser tools that open their own browser** (MCP servers such as Playwright) are normal MCP servers. They work, and they're shared like the others.
- **Computer use** is built into Claude Code on the Mac, for Pro, Max and Ultra plans.
  - Only one session at a time can use it, probably across accounts too.
  - Claude Code hides its own terminal from its screenshots. I check that it does the same with Lanes' window.
- **IDE link (VS Code's `/ide`)** works only for an account that uses the default folder, `~/.claude`. With decision 3A that's no Lanes account. VS Code has a per-project setting that could point it at an account's folder; that's for later.

### 4.8 Finding Claude Code
- **Where Lanes looks:**
  1. the path you set in Lanes' settings;
  2. `~/.local/bin/claude`, where the official installer puts it;
  3. your shell's `PATH`;
  4. Homebrew.
- **It checks `claude --version`.** It needs 2.1.280 or later; if the version is older, it shows the one command that updates it.
- **If Claude Code is missing,** Lanes shows Anthropic's install command, `curl -fsSL https://claude.ai/install.sh | bash`. A button runs it in a visible terminal. Homebrew's `brew install --cask claude-code` also works, but that version doesn't update itself.
- **The official install updates itself.** Lanes shows when a session is still on an older version and offers to restart it.

### 4.9 What Lanes relies on that Anthropic doesn't document

| What | Used for | If it stops working |
|---|---|---|
| `BROWSER` on the Mac | The sign-in page opens in the account's browser | Claude Code prints the link in the sign-in box; clicking it opens it in the account's browser |
| `email` and `subscriptionType` in `claude auth status`, and the "Login method" line of `--text` | Showing the email and the plan as Claude Code names it | The account shows "Signed in" only |
| Claude Code's session file (`sessions/<pid>.json`) | The claude.ai link of a session | The link in the terminal, or claude.ai/code |
| The hash in the folder name of very long project paths (the rest of the naming is documented) | Pointing memory at the right folder | When Lanes isn't sure, memory sharing is off for that folder, and it says so |
| Claude in Chrome's `list_connected_browsers` tool and its JSON answer (`deviceId`, `name`, `osPlatform`, `isLocal`, `onThisComputer`, `inUse`), called through the hidden `claude --claude-in-chrome-mcp` tool server (one MCP request on stdin) | The browsers connected to an account, in a conversation's header | The list says Claude Code didn't list the browsers; nothing else depends on it. A `claude -p --chrome` run allowed only that tool gives the same list, for a small model request |
| A conversation's transcript file (`projects/<folder>/<id>.jsonl`): its name, and its `custom-title` and `ai-title` records only (read incrementally) | Knowing that a conversation picked from Claude Code's own list was really picked, counting a folder's saved conversations, and showing each conversation under the name Claude Code gave it | Conversations show their folder's name (or the live terminal title). A picked session isn't kept in Lanes' list after it ends; the conversation stays in Claude Code's history, and the Resume window lists it again |
| A choice on Claude Code's screen (`❯ 1.` with a `2.` under it, or "Enter to confirm") within two seconds of a command sent from the chat's menus, such as `/model opus` | Bringing the terminal up over the chat when the command asks something first | The question waits in the terminal, one click away; the chat itself shows nothing |
| The lines of `claude mcp list` (its states are documented, not their layout) | How each connection is doing, in Settings, when asked | Connections show as not checked; the rest of the page doesn't need it |
| `plugins/installed_plugins.json` (its fields are documented, not how they're nested) and `mcpServers` in `.claude.json` and `.mcp.json` | Listing an account's plugins and connections | Plugins the settings name are still listed; `/plugin` and `/mcp` show the rest |
| `claude "/plugin"`: a command as the first message | "Browse plugins" opens on Claude Code's plugin screen | It opens on an empty prompt, where `/plugin` can be typed |
| Claude Code's prompt on its screen (`❯` between two lines) | Emptying it before Lanes types, putting the message `/rewind` went back to in Lanes' box, and taking back a message Claude hasn't read (the documented up arrow) | Lanes types as before; a message can't be taken back, and the window says so |
| How `/btw` draws its answer (a line of `▔`, the question, the answer, "esc to close") | Showing the answer in the chat's own card | The terminal comes up over the chat with the answer on it |

## 5. The stack (decision: native)

- **Recommended: a native Mac app in Swift and SwiftUI, with SwiftTerm as the terminal.**
  - **Why:**
    - It's small (about 15 MB) and fast.
    - It works like a Mac app: menu bar, notifications, open at login.
    - It's one programming language, and Apple's own tools sign and notarize it.
  - **SwiftTerm:**
    - It's open source (MIT) and maintained: version 1.99.2 came out on 29 Oct 2026. Several Mac terminal apps use it.
    - It supports what Claude Code's screen needs: full-screen mode, mouse, links, true colour, and the keyboard protocol that lets Shift+Enter add a new line.
  - **Risks:**
    - It has one main maintainer.
    - Some issues are still open. Trackpad scrolling in full-screen programs is one. Another (#800) stops `file:line` links being clickable.
    - So I pin version 1.99.2, and I test Claude Code in it first (step 2).
  - **The fallback:** xterm.js (the terminal inside VS Code) in a web view inside the same native app.
- **Electron with xterm.js:** this is the most proven combination with Claude Code. But the app would be around 200 MB, run web code, need hundreds of npm packages and feel less like a Mac app.
- **Tauri with xterm.js:** smaller than Electron, but it uses two languages (Rust and web) and is younger.
- **The build:** Swift Package Manager with Xcode 26.6's tools. Plain scripts make the app and the DMG, so there's no Xcode project file to keep in step.

## 6. Packaging and signing for other people (decision 7)

- **The package:**
  - One app for both Apple silicon and Intel Macs, for macOS 14 (Sonoma) or later.
  - It comes in a DMG with an Applications shortcut and the install guide.
- **Recommended: signed with a "Developer ID Application" certificate from your team, and notarized by Apple.**
  - They open the DMG, drag Lanes to Applications and open it, with no warnings.
  - Only the team's Account Holder can create this kind of certificate, and the membership must be active. No new cost.
  - **Your steps, once:**
    1. On this Mac, in Keychain Access, create a certificate request. I give you the exact clicks.
    2. In Chrome, on developer.apple.com, upload it, download the Developer ID Application certificate, and double-click it.
    3. In Chrome, on account.apple.com, create an app-specific password.
    4. Type that password once into a Terminal prompt I start. It goes into your Keychain, and I never see it.
  - From then on, a script signs, notarizes and packages each version.
- **Unsigned alternative:**
  - They open Lanes once through System Settings > Privacy & Security > "Open Anyway", and again after each update.
  - macOS also forgets the permissions they gave it each time.
- **The install guide** (`INSTALL.md`, and a copy in the DMG) covers:
  - what you need: macOS 14, a Claude plan with Remote Control (Pro, Max, Ultra, Team or Enterprise), and Claude Code, which Lanes helps install;
  - installing;
  - the first run: add an account, sign in, start a session;
  - the permissions macOS asks for (§8);
  - uninstalling.

## 7. Testing

- **Unit tests** for the parts that hold logic:
  - the clean start-up settings, including that `USER` gets through;
  - account folders (new, adopted, default);
  - finding Claude Code and reading its version;
  - reading sign-in status and session lists. These use real samples from this Mac, with emails, ids and paths removed;
  - project folder names;
  - sharing: links, the memory setting, the settings copy, existing files, synced skills, turning off, and not touching an account with a session Lanes didn't start. All in temporary folders;
  - the browser script;
  - the account terminal's start-up settings;
  - saved state.
- **Tests against the real `claude`, in throwaway folders with no sign-in:**
  - signed-out status;
  - an empty session list;
  - the sign-in link reaching the stand-in browser.
- **Claude Code in Lanes' terminal (step 2):**
  - full-screen mode;
  - scrolling with mouse and trackpad;
  - Shift+Enter;
  - links;
  - paste and dropped files;
  - resizing;
  - colours;
  - closing and reopening a window while the session keeps running.
- **The two-account run with you, on this Mac.** It uses a little of each account's usage.
  - You sign in account 1 in Chrome, and account 2 if it's a new folder.
  - We start sessions in both.
  - Each appears on claude.ai/code, in the right browser only.
  - Sharing works: memory, skills, settings, MCP.
  - Closing the window, quitting and resuming, stopping and restarting.
  - Claude in Chrome for each account, after your OK.
  - Computer use with Lanes' window open.
- **The packaged test, as someone else would install it:**
  - the DMG marked as downloaded from the internet;
  - Apple's Gatekeeper check;
  - the first run in a clean test home, with no accounts.
  - "Claude Code missing" is tested by pointing Lanes at a test home, never by touching your real `~/.local/bin/claude`, which your `.command` file uses.
- **Independent reviews:**
  - an Opus review after each major step;
  - an Opus QA pass before handing over.

## 8. Risks

| Risk | What I do about it |
|---|---|
| Claude Code changes how it works inside | Lanes uses documented commands and options. The undocumented things are in §4.9, each with its fallback. Tests run against the real `claude`, so changes show up |
| SwiftTerm mishandles Claude Code's screen | Tested in step 2, before anything else depends on it. The fallback is xterm.js inside the same native app |
| Sharing changes a running session, or the brain in `~/.claude` | Lanes only writes to an account when no session it didn't start is running there, unless you click "Apply now". It never removes or trashes `~/.claude` or the main folder, and it never writes to them, apart from empty memory folders |
| Sharing doesn't work as documented | Each kind is tested before it's switched on. Memory and settings use no links at all |
| Two accounts write the same memory file at once | Rare. They're plain files, the same as the Claude app and account 1 today |
| macOS permission prompts | They're all given to Lanes, so they cover every account: folders (Documents, Desktop, Downloads, iCloud Drive), Local Network, Notifications, and Accessibility and Screen Recording for computer use. The install guide lists them. Unsigned builds lose them after each update |
| The Mac sleeps | Sessions pause and Remote Control drops until it wakes. That's the "Keep the Mac awake" option |
| Remote Control rules (a plan that has it, no API keys, an Owner toggle on Team and Enterprise) | Lanes checks and explains in plain words |
| Leaving variables out could look like restricting how you sign in | Lanes shows what it left out, and you can let any one through for an account |
| Signing needs your steps on Apple's site | The unsigned fallback is documented |
| Arabic in a terminal | Terminals, Lanes included, don't join Arabic letters. claude.ai/code shows Arabic properly; the README says so |
| Lanes isn't sandboxed | Like Terminal, it has to run Claude Code with access to your files. It's signed, and it stores no secrets |
| Today's account-2 session | Lanes never stops a session it didn't start, and I won't touch it |

## 9. Build steps

Each step ends with its tests passing, and a local commit if you agree to decision 8.

1. **Skeleton:** the package, an empty app, the icon, the build script and `make test`, plus first versions of `README.md` and `AGENTS.md`.
2. **Terminal check:** SwiftTerm runs the real `claude` in a throwaway folder. Go or no-go for SwiftTerm.
3. **Core:** saved accounts, folders, clean start-up settings, finding Claude Code, the browser script.
4. **Status:** sign-in status, session lists, usage, regular refresh.
5. **Accounts UI:** sidebar, colours, add, rename, recolour, remove, and the sign-in sheet. I'll ask you to sign in account 1 here, once, so the next steps can test real sessions in throwaway folders.
6. **Sessions:** start, open, stop, restart and resume; the terminal for each account; menu bar, notifications, the quit flow, tabs and windows in the account's colour.
7. **Same brain:** the tests of each sharing method, then sharing and its settings screen, MCP, and the browser-control checklist. The Chrome test happens here, after your OK.
8. **Two-account run with you.**
9. **Packaging:** universal build, signing, DMG, install guide, the test as someone else.
10. **Final:** Opus review and QA, then `README.md`, `AGENTS.md` and `INSTALL.md` checked against the real app.

## Sources

- Anthropic's Claude Code docs, read 4 Nov 2026 at `https://code.claude.com/docs/en/`:
  - `authentication`: several accounts, sign-in order, Keychain
  - `agent-view`: background sessions and `claude agents --json`
  - `remote-control`
  - `memory`: imports, auto memory, `autoMemoryDirectory`
  - `skills`
  - `settings`: live reload, precedence
  - `statusline`: usage fields
  - `errors`: link refusals, usage-limit messages
  - `env-vars`
  - `chrome`: the extension pairs with its own account
  - `mcp`
  - `computer-use`
  - `desktop`: the CLI and Desktop comparison
  - `interactive-mode`: continuing after a reset
  - `fullscreen`
  - `terminal-config`
  - `setup`: the install command
  - `legal-and-compliance`: what third-party apps may not do
- Claude Code's changelog, read 4 Nov 2026: github.com/anthropics/claude-code
- Anthropic's Usage Policy (anthropic.com/legal/aup) and Consumer Terms (anthropic.com/legal/consumer-terms).
- Apple: Developer ID certificates (developer.apple.com/help/account/certificates/create-developer-id-certificates).
- SwiftTerm: github.com/migueldeicaza/SwiftTerm. `claude-account`: github.com/hamzarehmandeveloper/claude-account.
- Detailed research notes, outside the repo, in this session group's shared notes folder:
  - `claude-accounts-research-docs.md`
  - `claude-accounts-research-tools.md`
  - `claude-accounts-research-chrome-mcp.md`
