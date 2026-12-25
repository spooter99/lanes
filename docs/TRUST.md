# What Lanes touches, and what it never does

Lanes runs Anthropic's official Claude Code on your Mac, and shows it. That's all it does with your accounts. Everything below can be checked in the code; each row says where.

| Lanes reads | Why | Where |
|---|---|---|
| What `claude auth status` and `claude agents` say | Who's signed in, and what's running | `LanesCore/CLI` |
| Your saved conversations (`<account folder>/projects`) | To show them as a chat, and list them by name | `LanesCore/Chat`, `LanesCore/Sessions` |
| The reply Claude is writing, as Claude Code displays it (its `MessageDisplay` hook) | So the chat shows words as they come. One reply at a time, in a private file that's deleted when the session stops | `Support/bin/lanes-live-text` |
| The report Claude Code gives its status line | Limits, context used, model, pull request | `LanesCore/Usage` |
| The names and dates of your shell's start-up files, and what a fresh shell sets | The same `PATH` and tools as in Terminal | `LanesCore/Environment` |
| Your main Claude folder's settings, instructions, skills and MCP list | Only what you choose to share between accounts | `LanesCore/Sharing` |
| An account's settings, permission rules, hooks, connections, plugins, skills, instructions and Claude's notes, while Settings shows them | To show what's in effect. Names only: never the value of a key, a header or a variable, nor what's passed to a command | `LanesCore/Claude` |
| Chrome's list of profiles, and whether the Claude extension is in each | To open each account in its own profile | `LanesCore/Browser` |

| Lanes writes | Where |
|---|---|
| Its own lists, preferences and daily copies of them; what you've written and not sent, until you send it | `~/Library/Application Support/Lanes`, readable only by you |
| A private file with a session's MCP servers, deleted when the session ends | The same folder |
| What you choose to share: links, one import line, copied settings | The account's own folder, never `~/.claude`. Turning it off takes it out again |

What you choose for Claude Code in Settings stays in Lanes' own list, and is given to the sessions Lanes starts. No account's `settings.json` is changed for it. When you add, remove or sign in to a connection, Lanes runs Claude Code's own command for it (`claude mcp`), after showing you which. A key you type there goes to that command's input and nowhere else.

**Never**
- It never reads, copies, stores or sends sign-in tokens, passwords or codes. It doesn't open the Keychain. Signing in happens in Claude Code and your browser.
- It never sits between Claude Code and Anthropic, and never changes the Claude Code program.
- It never moves work from one account to another, adds usage up across accounts, or switches when a limit is reached.
- It sends nothing anywhere: no tracking, no crash reports, no accounts of its own.
- It never stops or changes a Claude session it didn't start.

**Good to know**
- When you look at a pull request's checks, Lanes asks GitHub's own `gh`, if it's on your Mac, as you would in Terminal (`gh pr checks`). It never does so by itself, and never sees your GitHub sign-in.
- Lanes isn't sandboxed, because Claude Code works in the folders you choose, as it does in Terminal.
- macOS asks before a program in Lanes uses the microphone, camera, calendars, contacts, photos or another app. It's asked in Lanes' name, and the answer covers everything run in Lanes.
- A web page Claude made opens in a separate view with no cookies or sign-ins. It can load things from the internet, as any page can.
- A site running on your Mac (localhost) opens in a view that can't go to any other site: links that lead away open in your browser. It forgets everything when Lanes quits.
- Lanes isn't made or endorsed by Anthropic. Claude is a trademark of Anthropic.
