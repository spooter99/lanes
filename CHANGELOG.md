# What's new in Lanes

## 0.11.3 (25 December 2026)

- ⌘V pastes a screenshot or a copied file into the writing box. macOS kept Paste greyed out when there was no text to paste.
- Pictures Claude looks at are small, at the end of the step's line, and a click opens one beside the chat. Steps that say the same thing share a line: “Used claude-in-chrome 3 times”.
- Lanes builds on slower Macs again: two expressions were too much for the compiler.

## 0.11.2 (25 December 2026)

The first public version, under the MIT licence.

- A file Claude sends you has a card where it was sent: open it beside the chat, drag it into another app, or copy it. A picture shows as itself.
- Pictures Claude looks at show in the chat, as it saw them. A click opens one.
- The installer builds for both Apple silicon and Intel again with newer developer tools.

## 0.11.1 (25 December 2026)

**Claude at work, as Claude shows it**
- Each agent Claude starts has a line of its own: what it's doing now, how long it has been at it and how much it has read. A click opens its conversation, which now ends with its report.
- A workflow shows its progress, its phases and every agent in them, live. Once it's over it folds away with what it took.
- While Claude works you see its own spark and its own word for it, with the time and the tokens. While it waits for its agents, it says so instead of “Thinking”.
- A step that's under way stays in its place, with its own clock and how much a command has printed.
- The Dock shows the right icon after an update.

## 0.11.0 (25 December 2026)

**A chat, not only a terminal**
- Conversations open as a chat: messages, each step Claude took, changes line by line, code with a Copy button. Claude Code still runs underneath, and ⌥⌘T shows its terminal.
- Claude's words appear as they're written.
- Permissions, questions, plans and trusting a folder have proper buttons, with the command or the change they're about. Number keys, arrows and Return work as in Claude Code.
- Claude's to-do list, and what runs in the background: a command's output and a helper's own steps open beside the chat and follow along.
- A site Claude runs on your Mac opens beside the chat, live, as wide as the panel or a phone.
- The mode (ask first, accept edits, plan, auto), the model and how hard it thinks are under the writing box. Shift-Tab changes the mode, as in Claude Code.
- Pages, documents, pictures, PDFs and code that Claude makes open beside the chat.
- A proper writing box. Writing to a stopped conversation continues it.
- Comment on the lines Claude changed: point at a line in the changes, click the plus, and send all your comments as one message.
- What you've written and not sent is still there after quitting: words, files and comments, on the New session page too.
- Under your own messages: copy, edit, go back to that point, or branch off into a new conversation. A message Claude hasn't read yet can be taken back.
- Branch off a whole conversation to try something else. The original stays as it is.
- Ask something on the side with ⌘; (or /btw) while Claude works. It isn't added to the conversation.
- Choose how much a chat shows: a summary, the steps, or everything open. ⌃O switches between them.
- The + menu takes screenshots, adds folders and skills, opens your connections and starts dictation.
- Right-click a link or a file in a reply to copy it, show it in Finder or add it to your message. Save code as a file; copy a table for a spreadsheet.
- Claude Code's own tools say what they did in plain words, and its housekeeping stays out of the way.
- Arabic and other right-to-left text reads properly.
- New session starts with a sentence, and can give Claude its own copy of the project.
- A calmer look. The purple one is in Settings > Look.

**Claude Code's own settings, in Lanes**
- Settings has the model, how hard it thinks, the style and language of answers, the mode new conversations begin in, when long ones are shortened, Claude's name on commits and more: for all accounts, or for one. Each shows what holds now, and where that comes from.
- Permission rules in plain words: "Run commands that start with npm test". Lanes shows the rule it makes, and checks it first. The rules in your account's settings are listed too.
- Connections (MCP): what each account has, whether it connects, and Add, Remove and Sign in, done by Claude Code itself. Keys go straight to it. Any of them can be left out of Lanes' sessions.
- Plugins and skills, on or off for Lanes' sessions. Helpers and commands are listed too, and open to read.
- Your CLAUDE.md files, and the notes Claude keeps about each project, to read in Lanes and open in your editor.
- None of it changes your accounts' settings files. Conversations get it when they start, and quiet ones can be restarted from Settings.

**Finding your way**
- Other computers: each account's sessions that run somewhere else, one click away on claude.ai in that account's browser. Save a session's link and it's in the sidebar and in ⌘K; paste one into ⌘K to open it.
- "Needs you" lists everything that's waiting, across accounts. ⌘J goes to the next, and the menu bar shows how many.
- ⌘K goes to any conversation, folder or action.
- Every conversation Claude Code has saved, not only those started in Lanes.
- One order everywhere, and accounts you can drag.
- Pin a conversation to keep it at the top, whichever account it's in.
- Group the sidebar by account, by project or by day; sort it by last active or by name; or see only what's running. Point at "Conversations" for the menu.
- Click a conversation's title for its details: account, folder, branch, model, how full it is, what it changed, what still runs, and Remote Control. ⌘I opens them too.
- Double-click the title to rename it where it stands.
- A pull request says how its review stands. With GitHub's `gh` on your Mac, the arrow beside it shows its checks, and can write Claude a message about the ones that fail.
- ⌃Tab goes back to the last conversation you used; hold ⌃ to choose from a list. ⇧⌘[ and ⇧⌘] go up and down the sidebar.
- ⌥-click opens a conversation beside the others, and ⌥⌘-click in its own window. ⌘-click still adds and removes one.
- Mark a conversation as unread to come back to it.
- Save a conversation as Markdown, from its menu.
- New session: choose the mode, the model, how hard Claude thinks, and which branch its own copy starts from, before the first message. Drop a folder on the page to work in it.

**Settings**
- Settings fill the window, as in Claude's app: Lanes' own, Claude Code's, and each account's. A search finds a setting by what you'd call it and takes you to it.
- Lanes can tell you when Claude finishes something long, with what it did. Choose which notifications you get, whether they make a sound, and whether the Dock shows a number.
- Every keyboard shortcut in one list: ⌘/.
- What Lanes keeps on this Mac, where it is, and a way to delete the search index.

**Lighter and safer**
- Quiet conversations go to sleep after 12 hours and wake when you write to them.
- Only one copy of Lanes opens at a time. Two could erase each other's list.
- A daily copy of Lanes' own lists, kept for two weeks.
- Files with MCP keys are deleted when their session ends.
- Much less work for the processor when nothing is happening.
- Conversations are kept for 90 days instead of 30, unless your settings say otherwise.
- Quitting waits until every session has really ended.
- What you've written and not sent is still there after quitting, or if Lanes ends by itself.
- Resume all starts a few sessions at a time.

**Fixed**
- Voice dictation, app control, calendars, contacts, photos and the camera work for programs run in Lanes. macOS asks first.
- A notification opens its conversation, and shows while Lanes is in front too.
- A changed `PATH` or `.zshrc` is picked up without quitting.
- Sessions on an older Claude Code say so, with a button to update them.
- ⌘F searches the terminal; ⌘+ and ⌘− change the text size at once, and ⌘+ works without Shift.
- Turning Option as the Meta key on or off changes terminals that are already open.
- Usage figures say which day they're from.
- Conversations where nothing was said no longer offer Resume.
- One that finished while you looked elsewhere still says so after it goes to sleep, or after Lanes quits.
- More options no longer leaves behind the folder, the account and the message you'd already picked.
- A stopped conversation can open in its own window.

## 0.10.0

Terminals beside conversations, themes, connected browsers. Earlier versions are on the releases page.
