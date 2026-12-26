# Installing Lanes

Lanes puts your coding agents in one window: Claude, for one account or several, and Codex, Grok and Gemini. Each runs as its maker's own program, signed in by you. Lanes isn't made by any of these companies.

## What you need

- A Mac with macOS 14 (Sonoma) or later.
- At least one agent, with your own account for it:

| Agent | Its program | What you need |
|---|---|---|
| Claude | Claude Code, by Anthropic | A plan that includes Claude Code: Pro, Max, Ultra, Team or Enterprise |
| Codex | Codex, by OpenAI | A ChatGPT plan that includes Codex, or an API key |
| Grok | Grok Build, by xAI | An account that can sign in to Grok Build, or an API key |
| Gemini | Antigravity, by Google | A Google account that can use Antigravity |

If a program isn't on your Mac, Lanes shows its maker's own install command and can run it for you. Use only your own accounts: the makers' terms don't allow sharing them.

## Install

1. Get the newest `Lanes.dmg` from [Releases](https://github.com/spooter99/lanes/releases), and open it. (Or build it yourself: [README](README.md#building-it).)
2. Drag **Lanes** onto **Applications**.
3. Open Lanes from Applications.

The first time, macOS says it can't check the app, because this copy isn't notarized by Apple. Click **Done**, then open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** next to Lanes. macOS asks once more: click **Open** and enter your Mac password. After that, Lanes opens normally.

## First run

The first page shows what's on your Mac already.

- **Claude:** if you use Claude Code in Terminal, click **Continue as** (your email), and you're done. If not, click **Add your Claude account** and sign in once, in your browser. Without Claude Code, the page offers **Install Claude Code** first.
- **Codex, Grok or Gemini:** click **Start with Codex**, say, if it's on your Mac and signed in. **Add another agent** shows how to get the others, or how to sign in.

Then **New session** (⌘N): choose a folder, say what you want, and press Return. Under the box you choose the agent and its model, how hard it thinks, and how much it may do without asking.

## Several agents

- **In one chat:** click the model under the writing box (⌥⌘M) and choose any agent's. A note says who takes over and which company gets what was said. Nothing goes until you send your next message.
- **Beside a chat:** begin a message with `@codex`, `@grok`, `@gemini` or `@claude`. The icon with two people, under an answer, asks another agent for a second opinion.
- **One task for several:** on **New session**, open the list of models, turn on **Several at once** and tick up to four. In a git project each works in its own copy. **Compare** (⌃⌘C) shows what each did, and **Keep this one** puts that work in your project, uncommitted, with an Undo.
- **Projects:** click **Projects** in the sidebar, then **New project**. Say what you want done, in its conversation. Its agent asks before it starts a chat, unless you turn on **Start chats without asking** in the project's settings.
  - In a git project each chat works in its own copy. When one is done, click **Bring it into the project**.

## Every day

- **What needs you** is at the top of the sidebar. ⌘J goes to the next one, and ⌘K finds any conversation, folder or action. ⌘/ lists every shortcut.
- **The signs in the sidebar:** an amber hand or question mark when an agent waits for you, a green tick when one finished while you weren't looking, a red mark when something went wrong, a moon for one that sleeps.
- **Side by side:** ⌥-click a conversation to open it beside the others, up to eight. ⌥⌘-click gives it a window of its own. Closing a pane leaves the conversation running.
- **Earlier conversations,** also the ones from Terminal, an editor or an agent's own app: click **earlier** under an account or an agent in the sidebar. Open one to read it; write to it and it goes on. Close it in the other place first: two programs shouldn't write to one conversation.
- **What's left of your limits:** click the ring under the writing box, or open an account's page. When 30% or less is left, the sidebar shows it too.
- **Terminals:** on **New session**, switch to **Terminal** at the top. It's a normal terminal in the folder you pick, where `claude` uses the account you chose.
- **Close the window,** and the agents go on working. Lanes stays in the menu bar.
- **Quit Lanes,** and it stops them, after asking. Nothing that was said is lost, and next time Lanes offers to carry on.
- **What belongs to a chat** is behind the button at its top right (⌥⌘I): what was made there, the files you sent each other, and what changed.
- **From your phone:** Claude's conversations are on claude.ai and in the Claude app too, through Claude Code's Remote Control. The same button has its switch, its link and a code to scan. On Team and Enterprise plans an Owner has to turn Remote Control on first. **Connect to claude.ai**, in Settings, turns it off for every new one.

## Several Claude accounts

Click **Add an account…** in Settings (⇧⌘N). Each gets its own folder and, if you use Chrome, its own Chrome profile, because two accounts in one profile share one claude.ai sign-in. The sign-in page opens in that profile. Lanes never sees your password or codes.

- **What they share:** project memory, instructions (`CLAUDE.md`), skills, agents and commands, settings, and MCP servers. You choose which for each account, in **Settings**, under its name. They come from your main Claude folder, normally `~/.claude`, which Lanes only reads.
  - Sign-ins and conversations are never shared. MCP servers with a sign-in of their own ask once for each account.
- **Limits:** each account has its own. When one runs out, Lanes shows Anthropic's options: wait, usage credits, a bigger plan or another model. It never moves your work to another account.
- **Claude in Chrome** works with the account that's signed in to the Chrome extension. For several accounts, install the extension in each one's profile and sign it in there. Then turn on **Claude can use this browser**, in that account's settings. Safari can't be controlled.

## What macOS may ask

- **Documents, Desktop or Downloads:** allow it if your projects are there. The agents work in the folders you choose.
- **Notifications:** Lanes tells you when a conversation needs you, and when one has finished. Settings > Notifications chooses which.
- **Local Network:** some tools reach a server on your network.
- **Accessibility and Screen Recording:** only if you use Claude Code's computer use.

macOS asks in Lanes' name, and the answer covers everything that runs in Lanes.

## Uninstall

1. Quit Lanes, then drag it from Applications to the Trash.
2. Lanes' own data is in `~/Library/Application Support/Lanes`: its lists, your projects' notes and files, and what was said with Codex, Grok and Gemini. Look before you delete it.
3. Your Claude accounts' folders stay where they are, usually in `~/.claude-accounts`. To sign one out first, choose **Remove Account…** in the menu on its page.
