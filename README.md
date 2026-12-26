<img src="docs/icon.png" width="112" alt="Lanes' icon: four lanes, each a step above the last, turning round one bright window">

# Lanes

**Every coding agent in one calm Mac window.** Claude, Codex, Grok and Gemini, side by side or one after another in the same chat. Give one task to several and keep the best, or talk to a project and let it hand out the work.

![A chat in Lanes, with every agent's models in one list](docs/pictures/chat.png)

Lanes runs each maker's own program, unchanged, signed in by you: Anthropic's Claude Code, OpenAI's Codex, xAI's Grok Build and Google's Antigravity. It never sees your sign-ins, never sits between an agent and its maker, and sends nothing anywhere itself. [What Lanes touches, and what it never does](docs/TRUST.md). It's free and open source, and none of these companies made or endorse it.

**[Install it](INSTALL.md)**, on macOS 14 or later. One agent is enough: Claude alone, or any of the others.

## Agents that work together

- **One list of models.** Choose a Codex, Grok or Gemini model in the middle of a chat with Claude, and that agent carries on, with a summary of what was said. Lanes tells you first which company that goes to. Choose Claude again, and it's back in its own thread, caught up.
- **Several at once.** Give the same task to up to four. Each works in its own copy of your project. Compare what they did, line by line, and keep the one you like: it goes into your project uncommitted, with an Undo. Or have one of them mix the best of all.
- **Ask another beside.** Type `@codex check this` in any chat, or ask for a second opinion with a click. It opens beside the chat and knows what was said there.

![Four agents' answers to one task, compared](docs/pictures/together.png)

## Projects you can talk to

A project has a goal, instructions, files and a memory of its own. Say what you need, and its agent starts a chat for each piece of work, follows them, and tells you what came of it. Each chat can be a different agent, in its own copy of the project: you bring in what it made with a click. Beside the conversation you see what waits for you, what's under way and what's done.

![A project: its conversation, and the chats it started](docs/pictures/project.png)

## What it's like

- **A chat, not a wall of text.** Messages, each step the agent took, changes line by line, code with a Copy button. When an agent asks something, you answer with a click or a key. Comment on changed lines, or ask something on the side.
- **Agents at work, as it happens.** Commands with their output, each of Claude's own agents on its own line, a workflow with its phases.
- **What they make, beside the chat.** Web pages, documents, pictures, PDFs, tables and code open next to it, and follow along as they change.
- **Everything in a chat, one click away.** Its artifacts, the files you and the agent sent each other, and a switch for Remote Control, to go on from claude.ai or your phone.
- **Nothing gets lost.** "Needs you" lists every chat that's waiting, with what it's asking. ⌘J goes to the next, ⌘K to anything. Conversations you had outside Lanes are there too.
- **Claude Code underneath.** ⌥⌘T shows its terminal: it's the same session. Go back to an earlier point, branch off, use every command.
- **Light on your Mac.** Quiet chats go to sleep and wake when you write to them.
- **Every language.** Arabic and other right-to-left text reads and types properly.
- **Settings you can find.** Lanes', each agent's and each account's, in one place with a search.
- **On a schedule.** "Every weekday at 9, in this folder, with this message."

![The agents' settings](docs/pictures/settings.png)

## Several Claude accounts

Work and personal, say. Each account is a Claude Code folder of its own, which is [Anthropic's documented way](https://code.claude.com/docs/en/authentication) to stay signed in to more than one, with its own sign-in, history and browser profile.

- If you like, they share one memory, instructions, skills, settings and MCP servers, so Claude knows the same things in each. You choose what, for each account.
- Lanes never moves a conversation from one Claude account to another, never adds their usage up, and never switches when one reaches its limit.

## Building it

You need Xcode. You don't need any account, even to try it: the demo has made-up ones, and a stand-in for each agent's program.

```bash
make run                          # build it and open it
make test                         # the tests
scripts/demo/review.sh build && scripts/demo/review.sh start    # the demo
```

[CONTRIBUTING.md](CONTRIBUTING.md) says how to help. [AGENTS.md](AGENTS.md) has the layout, the hard rules and what testing has found. [CHANGELOG.md](CHANGELOG.md) says what's new.

## Licence

[MIT](LICENSE). [What's inside](docs/LICENCES.md) has its own.

Lanes' icon is its own. The names and marks of Claude, OpenAI, Grok and Gemini belong to Anthropic, OpenAI, xAI and Google: they're here only to show which agent is at work, and the licence doesn't cover them. Lanes is an independent project: none of them made it, endorses it or has anything to do with its support.
