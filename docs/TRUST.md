# What Lanes touches, and what it never does

Lanes runs Anthropic's official Claude Code on your Mac, and shows it. If you use them, it does the same with OpenAI's Codex, xAI's Grok Build and Google's Antigravity: each is its maker's own program, unchanged, signed in by itself. That's all it does with your accounts. Everything below can be checked in the code; each row says where.

## What it reads

| Lanes reads | Why | Where |
|---|---|---|
| What `claude auth status` and `claude agents` say | Who's signed in, and what's running | `LanesCore/CLI` |
| Your saved conversations (`<account folder>/projects`) | To show them as a chat, and list them by name | `LanesCore/Chat`, `LanesCore/Sessions` |
| The reply Claude is writing, as Claude Code displays it (its `MessageDisplay` hook) | So the chat shows words as they come. One reply at a time, in a private file that's deleted when the session stops | `Support/bin/lanes-live-text` |
| The report Claude Code gives its status line | Limits, context used, model, pull request | `LanesCore/Usage` |
| The names and dates of your shell's start-up files, and what a fresh shell sets | The same `PATH` and tools as in Terminal | `LanesCore/Environment` |
| Your main Claude folder's settings, instructions, skills and MCP list | Only what you choose to share between accounts | `LanesCore/Sharing` |
| An account's settings, permission rules, hooks, connections, plugins, skills, instructions and Claude's notes, while Settings shows them | To show what's in effect. Names only: never the value of a key, a header or a variable, nor what's passed to a command | `LanesCore/Claude` |
| What `codex`, `grok` and `agy` say when Lanes asks, if they're on your Mac | Whether each is signed in, its plan, its models and its limits. No request to a model, and never the files with their settings or sign-ins | `LanesCore/Makers` |
| The conversations Codex, Grok Build and Antigravity have saved on this Mac, whoever began them, when you look for one | To list them, show one, and carry it on when you write to it. Each program is asked for them. To show one of Grok's, Lanes reads the file Grok's guide describes: opening it would change it. Nothing in any of them changes until you write | `LanesCore/Makers/MakerEarlier`, `CodexEarlier`, `ACPEarlier` |
| Which programs of theirs have such a conversation open | So two don't write to one at once. For Codex and Grok; Antigravity doesn't let it be seen, and the chat says so | `LanesCore/Makers/MakerEarlier` |
| What a project sets up to start by itself for Antigravity (`.agents/hooks.json` and the like) | To ask you before Gemini starts it | `LanesCore/Makers/ProjectPrograms` |
| The pages, documents and pictures your chats made | To show them small, in the chat, in “In this chat” and in a project's Overview | `Lanes/Chat/Pictures`, `Lanes/Projects/ProjectShelf` |
| Your project, with your own `git`, when agents work in copies of it | To make a copy, show what changed in it, and bring it into your project when you say so | `LanesCore/Makers/ProjectCopy*` |
| Chrome's list of profiles, and whether the Claude extension is in each | To open each account in its own profile | `LanesCore/Browser` |

## What it writes

| Lanes writes | Where |
|---|---|
| Its own lists, preferences and daily copies of them; what you've written and not sent, and what you sent, until its agent has come to it | `~/Library/Application Support/Lanes`, readable only by you. So is every row below that names no other place |
| What's said with Codex, Grok or Gemini, one file for each conversation, with the steps they took and what their commands printed. Also a copy of one begun outside Lanes, once you open it here | `chats`. Each of those programs keeps its own copy too, as it does in Terminal |
| What each of those programs last said about itself: its plan's name, models and limits. No name or address of yours | `makers.json` |
| For each project: your instructions, its notes and files, what each chat in it starts from, which news of its chats hasn't been told yet, and which of the things they made you've opened | `projects` |
| Which projects you let start programs of their own | `trusted.json` |
| Tasks you gave to agents in copies of a project, or to several at once: who has each, where its copy is, and what was brought in. Their answers and changes, written out when you ask one to look at the others' | `together.json`, `together` |
| The words of your conversations, for finding them, while search inside them is on | `search` |
| A private file with a session's MCP servers, deleted when the session ends | `mcp` |
| Pictures you paste, and links to files whose names an agent can't take | The Mac's own temporary folder, private to you, which macOS clears |
| What you choose to share: links, one import line, copied settings | The account's own folder, never `~/.claude`. Turning it off takes it out again |
| An agent's copy of a project (a git worktree), on a branch of its own that begins with `worktree-`. You get one when you ask for it, give a task to several, or keep chats in a project. When you've changed files there and not committed them, the branch begins with a commit that has those changes, on this Mac: without new files that may hold keys, like `.env`, and without changes that go through a filter of the project's own | `.claude/worktrees` in the project, where Claude Code puts its own. It goes when you remove it: Settings > Conversations lists them all. What an agent made there goes into the project itself only when you click, uncommitted |
| A note about each copy; the files from before, for 30 days after you bring a result in, so that Undo works; one line that keeps the copies out of `git status` | The project's own git folder |

What you choose for Claude Code in Settings stays in Lanes' own list, and is given to the sessions Lanes starts. No account's `settings.json` is changed for it. When you add, remove or sign in to a connection, Lanes runs Claude Code's own command for it (`claude mcp`), after showing you which. A key you type there goes to that command's input and nowhere else.

## What goes to which company

Lanes itself sends nothing. Each agent's program sends what it needs to its own maker, under that maker's terms and the settings of your account there: what you write to it, the files it reads, what its commands print, and the instructions it finds in your project. Claude Code's goes to Anthropic, Codex's to OpenAI, Grok Build's to xAI, and Antigravity's to Google. As the makers ask of apps, Lanes tells Codex, Grok Build and Antigravity its own name and version.

What was said with one agent reaches another company only in these ways:

- **You choose another agent for a conversation.** What was said there goes along with your next message. A note over the writing box says so, and names the company, before you send it.
- **You ask another agent beside a conversation**, with `@codex` or for a second opinion. The same note, or the menu, says so first.
- **You give one task to several.** Each gets the task as you wrote it. If you then ask one to look at the others' results, they're in the box for you to read before you send them.
- **A project's chats.** The agent that leads a project starts chats for pieces of the work. Whoever does one gets the task, and the project's instructions, list of files and notes. It can also begin with the files another chat changed. The leading agent reads what they answer. Before each new chat you're asked, and the question names the agent when it isn't the one you chose for the project's chats. The leading agent picks by itself only if you turn on “Start chats without asking”, or let it work in a mode that never asks.

## What a project's agent can do

It has a few tools of Lanes' (`lanes-tools`): start a chat, read one, write to it, stop it, mark it as done with, and put a file with the project's files. They work over a private socket, with a secret made for that one conversation, which is worth nothing once its program ends. It only reaches its own project's chats, and never one with another Claude account.

- It can't answer what a chat asks you. Only you can.
- A chat it starts never acts more freely than it does itself: when it asks before changing files, or only plans, so do its chats.
- What it writes to a chat says that it isn't you, there and in what the chat shows you. Its words can't run a command in Claude Code or bring in a file.
- What an agent says is handed to the next one as that agent's words, not as yours.
- After 30 things given to its chats without a word from you, it has to ask you first. Four chats work at the same time; the others wait.
- Claude reads and writes the project's own notes and files without asking you, as Claude Code does with its own memory: those two folders, and nothing beside them. The others go by their mode there, as anywhere. Notes are handed on as the agents', never as your instructions.
- It adds files only from the project's folders, never hidden ones like `.env`, and never over one that's there.

No rule makes an agent immune to what it reads: a web page or a file can try to talk it into something. So look at what you're asked to allow, and be careful with modes that don't ask.

## Never

- It never reads, copies, stores or sends sign-in tokens, passwords or codes. It doesn't open the Keychain. Signing in happens in each agent's own program and your browser.
- It never sits between an agent and its maker, and never changes any of their programs.
- It never passes a conversation to another company by itself: only in the ways above.
- It never moves a conversation from one Claude account to another, also not by way of another agent or a helper beside it, adds usage up across accounts, or suggests another account or agent when a limit is reached.
- It sends nothing anywhere: no tracking, no crash reports, no accounts of its own. “Report a problem” opens a page on GitHub with a text you've seen, without names, addresses or keys.
- It never stops or changes a session it didn't start.

## Good to know

- Each agent's program starts with what your shell sets, as in Terminal. That includes keys for other services you keep there. Lanes leaves out what's about Claude for the others, and for Claude Code what would change its sign-in.
- Your own programs can read what you can. An agent you let run any command can read your files, Lanes' among them, as it could in Terminal. Codex runs its commands in a sandbox, except the ones you allow outside it; the others ask you, by their modes.
- A project can bring programs of its own. Claude Code and Grok ask whether you trust the folder before they start any, and Codex leaves them out until you've told it to. Antigravity starts them with your first message and doesn't ask, so Lanes does: it shows which, and asks again when they change.
- In a copy of a project, Lanes doesn't run programs that the project's own git settings name (hooks, filters, a command to go online with). When you bring a result into the project itself, its filters run, as they do when you use git there.
- When you look at a pull request's checks, Lanes asks GitHub's own `gh`, if it's on your Mac, as you would in Terminal (`gh pr checks`). It never does so by itself, and never sees your GitHub sign-in. When you start copies from the main branch as it is online, your `git` fetches it.
- Lanes isn't sandboxed, because the agents work in the folders you choose, as they do in Terminal.
- macOS asks before a program in Lanes uses the microphone, camera, calendars, contacts, photos or another app. It's asked in Lanes' name, and the answer covers everything run in Lanes.
- A web page an agent made opens in a separate view with no cookies or sign-ins. It can load things from the internet, as any page can. The small picture of it in the chat and in a project is made by macOS: its scripts don't run there, and nothing is loaded.
- A site running on your Mac (localhost) opens in a view that can't go to any other site: links that lead away open in your browser. It forgets everything when Lanes quits.
- Lanes isn't made or endorsed by Anthropic, OpenAI, xAI or Google. Their names and marks are theirs.
