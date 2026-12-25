# Working on Lanes

Thank you for helping. You need a Mac with macOS 14 or later and Xcode. You don't need a Claude account to build Lanes, try it or run its tests.

```bash
make test                          # the tests
scripts/demo/review.sh build       # a separate copy, with its own app id
scripts/demo/review.sh start       # opens it with made-up accounts and a stand-in for Claude Code
scripts/demo/review.sh act "select session=s1"
scripts/demo/review.sh shot chat   # a picture of its window
scripts/demo/review.sh stop
```

The demo keeps to a home folder of its own, so it can't touch your accounts, conversations or an open Lanes. Its window stays off screen; take pictures of it, or run the app with your own test home (AGENTS.md, "Debug aids") to click around.

## Before you start

- For anything bigger than a small fix, open an issue first, so nobody does the same work twice.
- [AGENTS.md](AGENTS.md) has the layout and what testing has found. Its **Hard rules** aren't up for change: Lanes never touches sign-ins, never pools or switches accounts, and never disturbs sessions it didn't start.

## A good change

- Does one thing, and says in plain words what people will notice.
- Has a test when it changes logic. Logic lives in `LanesCore`, which has no interface code.
- Shows a picture, light and dark, when it changes how something looks.
- Works by keyboard and with VoiceOver, doesn't rely on colour alone, and reads right in Arabic.
- Uses short, plain words in the interface.
- Has no real emails, ids, paths or conversations in it, tests and pictures included.

Good places to begin: issues marked **good first issue**, translations and themes.
