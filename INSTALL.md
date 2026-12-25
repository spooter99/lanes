# Installing Lanes

Lanes runs Claude Code for each of your Claude accounts side by side, each in its own colour. It uses Anthropic's official Claude Code program, and it isn't made by Anthropic.

## What you need

- A Mac with macOS 14 (Sonoma) or later.
- A Claude plan that includes Claude Code and Remote Control: Pro, Max, Ultra, Team or Enterprise. On Team and Enterprise, an Owner has to turn Remote Control on.
- Claude Code itself. If it isn't installed, Lanes shows Anthropic's install command and can run it for you.
- Only your own Claude accounts. Anthropic's terms don't allow letting anyone else use your account.

## Install

1. Get the newest `Lanes.dmg` from [Releases](https://github.com/spooter99/lanes/releases), and open it. (Or build it yourself: [README](README.md).)
2. Drag **Lanes** onto **Applications**.
3. Open Lanes from Applications.

The first time, macOS says it can't check the app, because this copy isn't notarized by Apple. Click **Done**, then open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** next to Lanes. macOS asks once more: click **Open** and enter your Mac password. After that, Lanes opens normally.

## First run

1. **Claude Code:** the first page, **Get started**, says whether Lanes found it. If not, click **Install in a Lanes Terminal**, wait for it to finish, then click **Look again**.
2. **Add your accounts:** click **Add the Account You Use in Terminal** (shown when Claude Code is already signed in there), or **Add an Account…**.
   - **The account you use in Terminal and the Claude app** (`~/.claude`) comes first, already signed in.
   - **Another Claude account** gets its own folder and its own Chrome profile. **Add and sign in** opens its sign-in page in that profile: sign in and click **Authorize**. Lanes never sees your password or codes.
   - Name, colour, a folder you already use, the browser and what it shares are under **More options**.
3. Repeat for your other accounts. Each account needs its own browser profile: two accounts in one profile share one claude.ai sign-in, and Lanes warns about it.

## Every day

- **New session** (⌘N, or the top of the sidebar): click a recent folder to start at once with the account you last used there, or **Choose a Folder…**. **More Options** picks the account and, if you like, a name. The **Claude | Terminal** switch at the top starts Claude Code unless you switch it to Terminal (below).
  - The session runs Claude Code in that folder, with Remote Control on.
  - Claude Code names the conversation from what it's about (the same name its `/resume` list shows); double-click it at the top of the conversation to change that in Lanes.
  - Don't open one conversation in two places at once (two panes, or Lanes and the Claude app). Lanes marks it with ⚠ when that happens. Resume All leaves out a conversation that's open somewhere else, and its Resume button waits until you close it there.
- **The sidebar** lists each account's conversations and terminals: Claude's spark while one works, an amber hand or question mark when it needs you, a green tick when it finished while you weren't looking, a black or white dot when you marked it unread, a red mark when something went wrong, a moon while it sleeps.
  - Point at **Conversations** for a menu that groups them by account, project or day, sorts them, or shows only what's running. **Pin** in a conversation's menu keeps it at the top.
  - Click a conversation's title, or press ⌘I, for its folder, branch, model, changes and Remote Control.
- **Right-click an account** in the sidebar for New Session, New Terminal, Resume, Sign In, claude.ai, its settings, or **Remove Account…** (also in the account page's ⋯ menu).
- **Several at once:** ⌥-click or ⌘-click conversations in the sidebar to see up to eight side by side; ⌥⌘-click opens one in its own window. ⌃Tab goes back to the last one you used. Closing a pane leaves the conversation running.
- **Resume an earlier conversation** (**New session** > **More Options** > **Earlier conversation**, or **Resume…** on an account's page): pick a folder, and Claude Code lists that account's earlier conversations there, including ones from Terminal or the Claude app that used the same account folder. Pick one and it continues in Lanes. Don't pick one that's still open somewhere else.
  - Conversations from the Claude app and plain `claude` are kept in `~/.claude`. To resume those, add that folder as its own account (**Add Account** > **The account you use in Terminal and the Claude app**). The Resume window tells you when that's where they are.
  - **claude.ai** opens the same session in the account's browser. It also shows in the Claude phone app.
- **Close the window:** sessions keep running. Lanes stays in the menu bar (three lanes).
- **Quit Lanes:** it asks first, then stops the sessions. Claude Code keeps their conversations, and next time Lanes offers to resume them, except any you've opened somewhere else meanwhile.
- **A terminal for a project:** on **New session**, switch **Claude** to **Terminal**, then pick the folder (or right-click an account > **New Terminal…**). It's a normal terminal in that folder, where `claude` uses that account, and it doesn't need the account signed in.
  - It's listed under the account like a conversation. Closing its pane leaves it running; ⋯ has Stop, Restart (a new shell in the same folder) and Remove from Lanes.
  - When Lanes opens again, it offers the terminals that were running along with the conversations, and **Resume All** opens them again in their folders. What ran in them doesn't come back.
- **Usage:** a conversation's header shows what's left of its account's 5-hour and weekly limits, and when they reset. When one runs low (30% or less left), the sidebar shows it under the account too, orange then red. Usage appears once a session of that account has sent its first message.
- **Settings** (⌘,, or the gear at the foot of the sidebar): Lanes' own, Claude Code's and each account's. Type in its search to go straight to one. ⌘/ lists every keyboard shortcut.
- **The menu bar icon** shows every account, its usage, and the sessions that are running.
- **Browsers:** the globe in a conversation's header counts the Chrome browsers connected to that account (Claude in Chrome); it's blue when one is on another computer. Click it for the list:
  - Click a browser to open it. The first time, pick which Chrome profile on this Mac it is. The account's own profiles are listed first: the one Lanes opens its pages in, and any signed in to Chrome with its email. Everyone else's are under **Other Profiles**.
  - ⋯ renames it, or says it's on another computer (Claude Code can't always tell another Mac from this one).
  - Lanes checks when it opens and each time you open the list. A check takes a second or two and isn't a request to Claude, so it works even when the account is out of usage.

## Same brain

Each account can share these with your main Claude folder (normally `~/.claude`):

- project memory;
- instructions (`CLAUDE.md`);
- skills, agents and commands;
- settings;
- MCP servers.

Turn each one on or off in **Settings**, under the account's name. **Shared between accounts**, there too, chooses the main folder.

- MCP servers that need their own sign-in ask once per account.
- Sign-ins and conversations are never shared.

## Claude in Chrome (browser control)

Claude in Chrome only works with the account the Chrome extension is signed in to. To use it with several accounts:

1. Use one Chrome profile per account.
2. Install the Claude extension in each profile, and sign it in to that profile's account.
3. In Lanes, choose that profile as the account's browser, and tick **Browser control**.

Safari can't be controlled.

## Permissions macOS may ask for

- **Documents, Desktop or Downloads:** allow it if your projects are there. Claude Code works in the folders you choose.
- **Notifications:** Lanes tells you when a conversation needs you, and when Claude finishes something long. Settings > Notifications chooses which, and says so if macOS has them turned off.
- **Local Network:** some tools reach a server on your network.
- **Accessibility and Screen Recording:** only if you use Claude Code's computer use.

## Usage limits

Each account has its own limits. Lanes shows each account's usage and reset time. When one runs out, Lanes shows Anthropic's options:

- wait for the reset;
- usage credits (`/usage-credits`);
- a bigger plan;
- another model.

Lanes never moves your work to another account.

## Uninstall

1. Quit Lanes, then drag it from Applications to the Trash.
2. Lanes' own data is in `~/Library/Application Support/Lanes`.
3. Your accounts' folders stay where they are (usually `~/.claude-accounts/`).
   - To sign one out first, use **Remove Account… > Remove, Sign Out and Move Folder to Trash** on its page in Lanes.
