#!/usr/bin/env python3
"""Makes a home folder with made-up accounts and conversations, for trying Lanes and taking pictures.
Usage: make-home.py FOLDER [--many]   (a new folder; nothing outside it is touched)
--many: about 110 conversations over the last year, with long and Arabic names, as after months of use"""
import datetime, json, os, random, re, shutil, subprocess, sys, uuid
from claude_setup import write as write_claude_setup
from projects import write as write_projects
from earlier import write as write_earlier
home = os.path.realpath(sys.argv[1]); here = os.path.dirname(os.path.abspath(__file__))
if os.path.exists(home): sys.exit(f"{home} exists already")
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
iso = lambda minutes: (now - datetime.timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%SZ")
support = f"{home}/Library/Application Support/Lanes"
for d in (f"{home}/.local/bin", support, *(f"{home}/projects/{p}/src" for p in ("shop", "habit-app", "notes", "api"))): os.makedirs(d)
for program in ("claude", "gh", "codex", "grok", "agy"):
    if os.path.exists(f"{here}/{program}"): shutil.copy(f"{here}/{program}", f"{home}/.local/bin/{program}")
# The stand-ins come before anything of the same name on this Mac.
open(f"{home}/.zshrc", "w").write('export PATH="$HOME/.local/bin:$PATH"\n')
share = dict(memory=False, instructions=False, skills=False, settings=False, mcpServers=False)
accounts, ids = [], {}
for name, color in (("Work", "teal"), ("Personal", "orange"), ("Studio", "purple")):
    ids[name] = str(uuid.uuid4()).upper()
    accounts.append(dict(id=ids[name], name=name, color=color, folder={"custom": {"path": f"{home}/.claude-accounts/{name.lower()}"}}, browser={"displayName": "Default browser"},
                         sharing=share, browserControl=False, allowedVariables=[], applySharingNow=False, nameFollowsEmail=False, browserLabels={}, createdAt=iso(9000)))
json.dump(dict(version=1, accounts=accounts, preferences={"appearance": "dark"}), open(f"{support}/accounts.json", "w"))
counter = [0]
you = lambda text: [("user", text, {})]
claude = lambda text: [("assistant", [{"type": "text", "text": text}], {})]
def tool(name, given, result="ok", details=None, failed=False):
    counter[0] += 1; t = f"toolu_{counter[0]}"
    return [("assistant", [{"type": "tool_use", "id": t, "name": name, "input": given}], {}), ("user", [{"type": "tool_result", "tool_use_id": t, "content": result, "is_error": failed}], {"toolUseResult": details} if details else {})]
shop, api = f"{home}/projects/shop", f"{home}/projects/api"
page = open(f"{here}/receipt.html").read(); open(f"{shop}/receipt.html", "w").write(page)
open(f"{shop}/src/cart.ts", "w").write("import { round } from './money'\n\nexport function total(lines: Line[]) {\n  const sum = lines.reduce((a, l) => a + l.price * l.qty, 0)\n  return round(sum)\n}\n")
def edit(path, hunk, start=12): return tool("Edit", {"file_path": path, "old_string": "a", "new_string": "b"}, details={"filePath": path, "structuredPatch": [{"oldStart": start, "newStart": start, "lines": hunk}]})
main = (you("The checkout total is off by a cent on some orders. Can you find out why and fix it?") + tool("Grep", {"pattern": "round\\(", "path": shop}, "src/cart.ts:14") + tool("Read", {"file_path": shop + "/src/cart.ts"})
    + tool("Bash", {"command": "npm test -- cart", "description": "Run the cart tests"}, "FAIL", {"stdout": "FAIL src/cart.test.ts\n  expected 24.50, got 24.51", "stderr": ""})
    + claude("Found it. Each line is rounded **before** it's added, so three half-cents become a whole one. The fix is to add first and round once, at the end.")
    + edit(shop + "/src/cart.ts", [" export function total(lines: Line[]) {", "-  const amounts = lines.map(l => round(l.price * l.qty))", "-  return amounts.reduce((a, b) => a + b, 0)", "+  const sum = lines.reduce((a, l) => a + l.price * l.qty, 0)", "+  return round(sum)", " }"])
    + tool("Write", {"file_path": shop + "/src/cart.test.ts", "content": "x"}, details={"filePath": shop + "/src/cart.test.ts", "type": "create", "structuredPatch": [], "content": "test('adds before rounding', () => {\n  expect(total(threeHalves)).toBe(24.5)\n})"})
    + tool("Bash", {"command": "npx tsc --noEmit", "description": "Typecheck"}, "", {"stdout": "", "stderr": ""}) + tool("Bash", {"command": "npm test", "description": "Run all the tests"}, "ok", {"stdout": "12 passed", "stderr": ""})
    + claude("The total is right now, and a new test covers it.\n\n```ts\nconst sum = lines.reduce((a, l) => a + l.price * l.qty, 0)\nreturn round(sum)\n```\n\n| Order | Before | After |\n|:--|--:|--:|\n| 3 × beans | $24.51 | $24.50 |\n| 2 × papers | $13.00 | $13.00 |\n\nWorth knowing:\n- Refunds use the same function, so they're fixed too\n- Old orders keep the total they were charged")
    + you("Make a page that shows the new receipt") + tool("Write", {"file_path": shop + "/receipt.html", "content": page}, details={"filePath": shop + "/receipt.html", "type": "create", "structuredPatch": [], "content": page})
    + claude("Here's the receipt page. The total adds up from the lines, and **Pay now** shows its paid state when you click it."))
arabic = (you("ممتاز، اشرح لي التغيير بالعربي") + tool("Read", {"file_path": shop + "/src/cart.ts"})
    + claude("## ما الذي تغيّر؟\n\nكان الكود يقرّب سعر كل سطر **قبل** الجمع، فتتراكم الفروق الصغيرة ويظهر سنت زائد في المجموع.\n\n1. الآن نجمع الأسعار أولاً، ثم نقرّب مرة واحدة في النهاية\n2. التعديل في الملف `cart.ts`، وأضفت اختباراً يغطي هذه الحالة\n3. المبالغ المستردة تستخدم الدالة نفسها، فأُصلحت أيضاً\n\n| الطلب | قبل | بعد |\n|:--|--:|--:|\n| ٣ × بن | ٢٤٫٥١ | ٢٤٫٥٠ |"))
fetch = (you("migrate the API client to fetch with retries") + edit(api + "/src/client.ts", ["-import axios from 'axios'", "+import { withRetry } from './retry'", " ", "-  return axios.get(url)", "+  return withRetry(() => fetch(url))"], 1)
    + tool("Write", {"file_path": api + "/src/retry.ts", "content": "x"}, details={"filePath": api + "/src/retry.ts", "type": "create", "structuredPatch": [], "content": "\n".join(f"line {i}" for i in range(47))})
    + claude("Swapped axios for native `fetch` with a `withRetry` wrapper: exponential backoff, jitter, capped at 3 attempts on 429 and 503.") + tool("Bash", {"command": "npm test", "description": "Run tests"}, "Error: exit 1", failed=True))
short = lambda a, b: you(a) + claude(b)
rows = [("Work", "shop", "Fix checkout total rounding", 4, main), ("Work", "shop", "شرح التغيير بالعربي", 12, arabic), ("Work", "api", "Migrate API client to fetch with retries", 30, fetch), ("Work", "api", "Speed up the nightly import", 300, short("Speed it up", "It now takes 4 minutes instead of 31.")),
        ("Work", "notes", "Rewrite the onboarding guide", 1500, short("Rewrite it", "Done.")), ("Personal", "habit-app", "Dark mode for the habit app", 20, short("Add dark mode", "Added, and it follows the system.")), ("Personal", "notes", "Plan the trip budget sheet", 800, short("Plan it", "Planned.")), ("Studio", "shop", "Product photos page layout", 90, short("Layout", "Done."))]
if "--many" in sys.argv:
    chance = random.Random(7); places = ("shop", "habit-app", "notes", "api", "website", "mobile", "infra", "design-system", "research")
    for p in places: os.makedirs(f"{home}/projects/{p}/src", exist_ok=True)
    names = ["Fix the login page on Safari", "Why is the build slow since last week, and which of the packages we added in October makes it so much slower than before?", "إصلاح صفحة تسجيل الدخول", "Upgrade to the new payment library", "مراجعة نصوص الصفحة الرئيسية وترجمتها إلى العربية مع الحفاظ على المعنى الأصلي في كل فقرة", "Write release notes", "Add search to the settings page",
             "Clean up old feature flags", "Move images to the new bucket and make sure that nothing that still links to the old one breaks", "تصميم صفحة الأسعار", "Tests for the import job", "Explain the auth flow", "Rename the API routes", "Shorter onboarding", "Accessibility pass on forms", "خطة إطلاق النسخة الجديدة", "Look into the memory leak in the worker", "Dates show in the wrong time zone"]
    for i in range(102):
        title = names[i % len(names)] + ("" if i < len(names) else f" ({i // len(names) + 1})")
        rows.append((chance.choices(("Work", "Personal", "Studio"), (6, 3, 2))[0], chance.choice(places), title, int(45 + 60 * 24 * 400 * (i / 102) ** 3), short(title, "Done.")))
records = []
for n, (account, folder, title, minutes, turns) in enumerate(rows, 1):
    conversation, cwd = str(uuid.uuid4()), f"{home}/projects/{folder}"
    d = f"{home}/.claude-accounts/{account.lower()}/projects/" + re.sub(r"[^A-Za-z0-9]", "-", cwd); os.makedirs(d, exist_ok=True); parent = None
    with open(f"{d}/{conversation}.jsonl", "w") as f:
        for i, (kind, content, extra) in enumerate(turns):
            u = str(uuid.uuid4())
            f.write(json.dumps(dict(parentUuid=parent, cwd=cwd, type=kind, uuid=u, timestamp=iso(minutes + len(turns) - i), message=dict(role=kind, content=content), **extra), ensure_ascii=False) + "\n"); parent = u
        f.write(json.dumps(dict(type="ai-title", aiTitle=title), ensure_ascii=False) + "\n")
    os.utime(f"{d}/{conversation}.jsonl", (now.timestamp() - minutes * 60,) * 2)
    records.append(dict(id=str(uuid.uuid4()).upper(), kind="claude", accountId=ids[account], name=f"s{n}", folder=cwd, conversationId=conversation, remoteControl=True, browserControl=False, createdAt=iso(minutes + 60), lastStartedAt=iso(minutes), running=False, autoTitle=title))
records.append(dict(id=str(uuid.uuid4()).upper(), kind="terminal", accountId=ids["Work"], name="shop", folder=shop, conversationId="", remoteControl=False, browserControl=False, createdAt=iso(200), lastStartedAt=iso(200), running=False))
records.append(dict(id=str(uuid.uuid4()).upper(), kind="claude", accountId=ids["Studio"], name="empty", folder=f"{home}/projects/notes", conversationId=str(uuid.uuid4()), remoteControl=False, browserControl=False, createdAt=iso(300), lastStartedAt=iso(300), running=False))
records += write_projects(home, ids)
json.dump(records, open(f"{support}/sessions.json", "w"))
write_claude_setup(home)
write_earlier(home)
# Real git projects, so that agents can work in copies of them. This Mac's own git settings stay out of it.
clean = {"PATH": "/usr/bin:/bin", "HOME": home, "GIT_CONFIG_NOSYSTEM": "1", **{f"GIT_{who}_{what}": value for who in ("AUTHOR", "COMMITTER") for what, value in (("NAME", "Sam"), ("EMAIL", "sam@example.com"))}, **{k: os.environ[k] for k in ("DEVELOPER_DIR",) if k in os.environ}}
for p, branch in (("shop", "fix/cart-total"), ("api", "main")):
    top = f"{home}/projects/{p}"
    if not os.listdir(f"{top}/src"): open(f"{top}/src/index.ts", "w").write("export const name = '" + p + "'\n")
    for command in (["init", "-q", "-b", branch], ["add", "-A"], ["commit", "-qm", "The " + p]): subprocess.run(["git", "-C", top, *command], env=clean, check=True)
print(f"{home}: {len(accounts)} accounts, {len(records)} conversations and terminals")
