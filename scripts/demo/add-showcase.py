#!/usr/bin/env python3
"""Adds two conversations to a demo home made by make-home.py, for judging the chat's look and speed:
"show" (one of everything: steps, lists, quotes, tables, Arabic, a plan, a question, pictures) and
"big" (2,000 records by default). Usage: add-showcase.py HOME [RECORDS]   (Lanes must be closed)"""
import base64, datetime, json, os, re, struct, sys, uuid, zlib
home = os.path.realpath(sys.argv[1]); records = int(sys.argv[2]) if len(sys.argv) > 2 else 2000
support = f"{home}/Library/Application Support/Lanes"; shop = f"{home}/projects/shop"
sessions = json.load(open(f"{support}/sessions.json"))
if any(s["name"] == "show" for s in sessions): sys.exit("already there")
account = next(s for s in sessions if s["name"] == "s1")["accountId"]
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0); n = 0
def png(w, h, f):
    rows = b"".join(b"\0" + b"".join(bytes(f(x / w, y / h)) for x in range(w)) for y in range(h))
    part = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")
picture = png(240, 160, lambda x, y: (int(60 + 160 * x), int(90 + 70 * y), int(200 - 90 * x)) if (x - .5) ** 2 + (y - .5) ** 2 > .06 else (245, 238, 220))
open(f"{shop}/chart.png", "wb").write(picture)
os.makedirs(f"{shop}/docs", exist_ok=True); open(f"{shop}/docs/rounding.md", "w").write("# Rounding\n\nAdd first, round once.\n\n- Lines stay exact\n- The total is rounded\n")
you = lambda text: [("user", text, {})]
claude = lambda text: [("assistant", [{"type": "text", "text": text}], {})]
think = lambda s: [("assistant", [{"type": "thinking", "thinking": ""}], {"thinkingDurationMs": s * 1000})]
def tool(name, given, result="ok", details=None, failed=False):
    global n; n += 1; t = f"toolu_s{n}"
    return [("assistant", [{"type": "tool_use", "id": t, "name": name, "input": given}], {}), ("user", [{"type": "tool_result", "tool_use_id": t, "content": result, "is_error": failed}], {"toolUseResult": details} if details else {})]
def edit(path, hunk, start=12): return tool("Edit", {"file_path": path, "old_string": "a", "new_string": "b"}, details={"filePath": path, "structuredPatch": [{"oldStart": start, "newStart": start, "lines": hunk}]})
bash = lambda said, command, out="", failed=False: tool("Bash", {"command": command, **({"description": said} if said else {})}, out, None if failed else {"stdout": out, "stderr": ""}, failed)
read = lambda path: tool("Read", {"file_path": path}, "1\timport { round } from './money'\n2\t\n3\texport function total(lines: Line[]) {\n4\t  const sum = lines.reduce((a, l) => a + l.price * l.qty, 0)\n5\t  return round(sum)\n6\t}")
rich = """## What changed

The total was rounded **per line**, so half-cents piled up. It now adds first and rounds once, in `src/cart.ts`. The old way is *still* used by the export job, which reads `total_cents` and never sees fractions.

1. **Cart**: `total()` adds the exact amounts, then calls `round()` once. This one is long enough to wrap, so you can check that the second line lines up with the first word and not with the number.
2. **Refunds** use the same function
   - Partial refunds keep their own rounding
   - Full refunds match the order to the cent
3. **Tests**: see `docs/rounding.md`

### Still open

- [x] Fix the cart
- [x] Cover it with a test
- [ ] Tell the accounting team, who [asked about this](https://example.com/issues/42) last week

> Money is stored in cents everywhere except here.
> That's why nothing else was wrong.

You can run it yourself:

```sh
npm test -- cart      # only the cart
npm run dev -- --port 5173
```

| Where | Rounded | Notes |
|:--|:--|:--|
| Cart | Once, at the end | Was once per line, which is where the extra cent came from on orders with three or more lines at half-cent prices |
| Refund | Once | Uses the same function |
| Export | Never | Reads `total_cents` |

See http://localhost:5173/cart for the result."""
mixed = """تم إصلاح `src/cart.ts` بالكامل، والآن المجموع **صحيح** في كل الطلبات. الدالة `total()` تجمع الأسعار أولاً ثم تقرّب مرة واحدة فقط في نهاية الحساب، ولذلك لا تتراكم الفروق الصغيرة.

- [x] إصلاح السلة
- [ ] إبلاغ فريق المحاسبة
- مراجعة API الخاص بالمبالغ المستردة
  - المبالغ الجزئية فقط

> المبالغ مخزنة بالسنت في كل مكان آخر.

| الملف | السطر | الحالة |
|:--|--:|:--|
| `src/cart.ts` | 14 | تم |
| `src/refund.ts` | 208 | قيد المراجعة، وسيحتاج إلى اختبار إضافي للمبالغ الجزئية |

The English summary: it adds first, then rounds once."""
steps = [edit(f"{shop}/src/components/AlignmentGrid.tsx", ["+line"] * 28 + ["-old"] * 9), edit(f"{shop}/src/lib/easing.ts", ["+line"] * 6), bash("Typecheck", "npx tsc --noEmit"),
         read(f"{shop}/src/lib/spring.ts"), edit(f"{shop}/src/lib/spring.ts", ["+line"] * 71), tool("Grep", {"pattern": "round\\(", "path": shop}, "src/cart.ts:14"),
         bash("Build", "npm run build", "built in 1.2s"), edit(f"{shop}/src/styles/shapes.css", ["+a"] * 47 + ["-b"] * 4)]
todos = [{"content": c, "status": s} for c, s in (("Find the rounding", "completed"), ("Fix the cart", "completed"), ("Tell accounting", "pending"))]
show = (you("Compare these and tell me which is right @" + shop + "/chart.png @" + shop + "/docs/rounding.md") + think(3) + sum(steps, []) + bash(None, "git status --short", " M src/cart.ts") + tool("TodoWrite", {"todos": todos}) + sum(steps[:3], [])
    + bash("Run the whole test suite with coverage", "npm test -- --coverage", "Error: 1 failed\n  expected 24.50, got 24.51\n  at src/cart.test.ts:14", True) + bash("Run it again", "npm test", "12 passed")
    + claude(rich) + you("[Image #1] وماذا عن الملخص بالعربي؟") + read(f"{shop}/src/cart.ts") + claude(mixed)
    + [("user", [{"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": base64.b64encode(picture).decode()}}, {"type": "text", "text": "Is this chart right?"}], {})]
    + tool("AskUserQuestion", {"questions": [{"question": "Which currency should the chart use?", "options": [{"label": "US dollars"}, {"label": "Euros"}]}]}, "ok", {"answers": {"Which currency should the chart use?": "US dollars"}})
    + tool("ExitPlanMode", {"plan": "## Redraw the chart\n\n1. Read the orders from `src/cart.ts`\n2. Draw one bar per day\n3. Label the axis in dollars\n\nNothing else changes."}, "ok")
    + tool("Write", {"file_path": f"{shop}/chart.png", "content": "x"}) + tool("Write", {"file_path": f"{shop}/docs/rounding.md", "content": "# Rounding\n"}) + claude("The chart is redrawn in dollars.")
    + [("user", "<command-name>/effort</command-name><command-args>high</command-args>", {}), ("user", "<local-command-stdout>Set effort level to high: comprehensive implementation with extensive testing</local-command-stdout>", {})]
    + you("Here's the log:\n" + "\n".join(f"[{i:02d}:14:0{i % 10}] order {1000 + i} total {24 + i / 100:.2f}" for i in range(40))) + [("user", "[Request interrupted by user]", {})]
    + [("system", None, {"subtype": "compact_boundary"})] + you("Go on") + tool("Agent", {"description": "Check every price in the catalogue", "prompt": "Look for prices with **fractions of a cent**.\n\n- Report the file\n- Report the line"}, "Found none.")
    + [("assistant", [{"type": "text", "text": "API Error: 529 Overloaded. Try again in a moment."}], {"isApiErrorMessage": True})])
big = []
while len(big) < records:
    i = len(big)
    big += you(f"Question {i}: can you look at part {i} and fix what's wrong with it?") + sum((steps[(i + k) % len(steps)] for k in range(3 + i % 14)), []) + claude(rich if i % 3 else mixed) + bash(f"Check part {i}", "npm test", "ok\n" * (i % 30)) + claude(f"Part {i} is **done**: `src/cart.ts` is right now.")
for name, title, turns in (("show", "One of everything", show), ("big", "A very long conversation", big[:records])):
    conversation, parent = str(uuid.uuid4()), None
    d = f"{home}/.claude-accounts/work/projects/" + re.sub(r"[^A-Za-z0-9]", "-", shop); os.makedirs(d, exist_ok=True)
    with open(f"{d}/{conversation}.jsonl", "w") as f:
        for i, (kind, content, extra) in enumerate(turns):
            u = str(uuid.uuid4()); at = (now - datetime.timedelta(seconds=11 * (len(turns) - i) + 400)).strftime("%Y-%m-%dT%H:%M:%SZ")
            f.write(json.dumps(dict(parentUuid=parent, type=kind, uuid=u, timestamp=at, **({"message": dict(role=kind, content=content)} if content else {}), **extra), ensure_ascii=False) + "\n"); parent = u
        f.write(json.dumps(dict(type="ai-title", aiTitle=title), ensure_ascii=False) + "\n")
    stamp = now.strftime("%Y-%m-%dT%H:%M:%SZ")
    sessions.append(dict(id=str(uuid.uuid4()).upper(), kind="claude", accountId=account, name=name, folder=shop, conversationId=conversation, remoteControl=True, browserControl=False, createdAt=stamp, lastStartedAt=stamp, running=False, autoTitle=title))
json.dump(sessions, open(f"{support}/sessions.json", "w"))
print(f"{home}: added show and big ({min(len(big), records)} records)")
