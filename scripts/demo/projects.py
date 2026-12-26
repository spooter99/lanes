"""The demo's projects: "Faster checkout" and "Winter cookbook", each with a conversation that leads it, chats by
different agents, files, instructions and notes; and one that's archived. Used by make-home.py."""
import datetime, json, os, re, struct, uuid, zlib

LANES = {"codex": "C0DE0000-0000-4000-8000-000000000001", "grok": "C0DE0000-0000-4000-8000-000000000002", "google": "C0DE0000-0000-4000-8000-000000000003"}
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
at = lambda minutes: now - datetime.timedelta(minutes=minutes)
iso = lambda minutes: at(minutes).strftime("%Y-%m-%dT%H:%M:%SZ")
new = lambda: str(uuid.uuid4()).upper()


def png(w, h, f):
    rows = b"".join(b"\0" + b"".join(bytes(f(x / w, y / h)) for x in range(w)) for y in range(h))
    part = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")


def bars(x, y):
    """Seconds each step of the checkout takes."""
    steps = (.30, .86, .52, .22, .40); i = int((x - .08) / .17); inside = 0 <= i < 5 and .02 < (x - .08) % .17 < .14 and 1 - y - .1 < steps[i] * .82 and y < .9
    return ((217, 119, 87) if i == 1 else (120, 170, 176)) if inside else (250, 249, 245)


def cover(x, y):
    """A bowl of soup on a dark table, from above, with cream and a few seeds."""
    far = lambda a, b, r: (x - a) ** 2 + ((y - b) * 4 / 3) ** 2 < r * r
    if any(far(a, b, .012) for a, b in ((.42, .5), (.57, .52), (.5, .66), (.6, .62), (.41, .61))): return (74, 112, 62)
    if far(.5, .57, .085) and not far(.52, .555, .062): return (250, 232, 205)
    if far(.5, .57, .2): return (214, 108, 44)
    if far(.5, .57, .25): return (244, 236, 220)
    return (52, 66, 80) if y > .16 or not (.2 < x < .8 and .07 < y < .1) else (244, 236, 220)


def web_page(title, body, look="light"):
    """A small page as an agent would make it."""
    ground, ink, card, line = dict(light=("#f6f4ee", "#23211d", "#fff", "#e4e0d5"), dark=("#14171c", "#eef1f5", "#1d2229", "#2c333d"), warm=("#fff6ec", "#3a2415", "#fff", "#f0dcc6"))[look]
    return (f"<!DOCTYPE html><meta charset=utf8><title>{title}</title><style>body{{margin:0;padding:44px 48px;font:17px/1.55 -apple-system;background:{ground};color:{ink}}}h1{{font:600 40px/1.15 Georgia;margin:0 0 10px}}"
            f"p{{margin:0 0 20px}}section{{background:{card};border:1px solid {line};border-radius:16px;padding:22px 26px;margin:0 0 16px}}b{{font-size:30px;display:block}}.row{{display:grid;grid-template-columns:1fr 1fr;gap:16px}}"
            f"i{{display:block;height:14px;border-radius:7px;background:#14b8a6;margin:8px 0}}i+i{{background:#d97757}}</style><h1>{title}</h1>{body}")


def pdf(title, lines):
    """One sheet of text."""
    esc = lambda t: t.replace("(", "\\(").replace(")", "\\)")
    text = f"BT /F1 26 Tf 56 760 Td ({esc(title)}) Tj /F1 13 Tf 0 -20 Td " + " ".join(f"0 -24 Td ({esc(l)}) Tj" for l in lines) + " ET"
    parts = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
             f"<< /Length {len(text)} >>\nstream\n{text}\nendstream", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    out, places = b"%PDF-1.4\n", []
    for i, part in enumerate(parts, 1): places.append(len(out)); out += f"{i} 0 obj\n{part}\nendobj\n".encode()
    return out + f"xref\n0 {len(parts) + 1}\n0000000000 65535 f \n".encode() + b"".join(b"%010d 00000 n \n" % p for p in places) + f"trailer << /Size {len(parts) + 1} /Root 1 0 R >>\nstartxref\n{len(out)}\n%%EOF".encode()


# What's said, in both forms: Claude Code's own records, and Lanes' chat log for the other agents.
you = lambda text: ("you", text)
says = lambda text: ("says", text)
def edit(path, added, removed): return ("edit", path, added, removed)
def ran(what, command, out=""): return ("ran", what, command, out)
def wrote(path, content): return ("wrote", path, content)
def started(title, task, record): return ("started", title, task, record)
def published(title, path, page): return ("published", title, path, page)
def added(name, path): return ("added", name, path)
def news(*lines):
    """What Lanes tells the project's agent about its chats: (chat, title, what happened, what changed, its last words)."""
    said = [f"- [{chat[:8].lower()}] “{title}” {what}" + (f", {changed}" if changed else "") + (f": {words}" if words else "") for chat, title, what, changed, words in lines]
    return ("you", "\n".join(["<project-update>", "From Lanes, not from the person. News of this project's chats:", *said, "Tell the person briefly what came of it and what's next.", "</project-update>"]))


def claude_file(home, account, cwd, title, minutes, turns):
    conversation, parent, count = str(uuid.uuid4()), None, 0
    folder = f"{home}/.claude-accounts/{account.lower()}/projects/" + re.sub(r"[^A-Za-z0-9]", "-", cwd); os.makedirs(folder, exist_ok=True)
    lines = []
    def rec(kind, content, **extra):
        nonlocal parent
        u = str(uuid.uuid4())
        lines.append(dict(parentUuid=parent, cwd=cwd, type=kind, uuid=u, message=dict(role=kind, content=content), **extra)); parent = u
    def tool(name, given, result, details=None):
        nonlocal count
        count += 1; t = f"toolu_p{count}"
        rec("assistant", [{"type": "tool_use", "id": t, "name": name, "input": given}])
        rec("user", [{"type": "tool_result", "tool_use_id": t, "content": result}], **({"toolUseResult": details} if details else {}))
    for kind, *a in turns:
        if kind == "you": rec("user", a[0])
        elif kind == "says": rec("assistant", [{"type": "text", "text": a[0]}])
        elif kind == "edit":
            hunk = ["+" + l for l in a[1]] + ["-" + l for l in a[2]]
            tool("Edit", {"file_path": a[0], "old_string": "a", "new_string": "b"}, "ok", {"filePath": a[0], "structuredPatch": [{"oldStart": 12, "newStart": 12, "lines": hunk}]})
        elif kind == "ran": tool("Bash", {"command": a[1], "description": a[0]}, a[2] or "ok", {"stdout": a[2] or "ok", "stderr": ""})
        elif kind == "wrote": tool("Write", {"file_path": a[0], "content": a[1]}, "ok", {"filePath": a[0], "type": "create", "structuredPatch": [], "content": a[1]})
        elif kind == "published": tool("Artifact", {"title": a[0], "file_path": a[1]}, f"Published at https://claude.ai/artifacts/{a[2]}")
        elif kind == "added": tool("mcp__lanes__add_file", {"name": a[0], "path": a[1]}, f"Added “{a[0]}” to the project's files: {a[1]}")
        elif kind == "started": tool("mcp__lanes__start_chat", {"title": a[0], "task": a[1]}, f"Started “{a[0]}” (chat {a[2][:8].lower()}). Lanes tells you here when it's done or needs something.")
    for i, line in enumerate(lines): line["timestamp"] = (at(minutes) - datetime.timedelta(seconds=20 * (len(lines) - i))).strftime("%Y-%m-%dT%H:%M:%SZ")
    path = f"{folder}/{conversation}.jsonl"
    with open(path, "w") as f:
        for line in lines + [dict(type="ai-title", aiTitle=title)]: f.write(json.dumps(line, ensure_ascii=False) + "\n")
    os.utime(path, (at(minutes).timestamp(),) * 2)
    return conversation


def chat_log(support, record, maker, minutes, turns):
    os.makedirs(f"{support}/chats", exist_ok=True)
    call = lambda kind, title, detail, **more: {"tool": {"_0": dict(dict(kind=kind, title=title, detail=detail, verb="", words="", state="done", output="", toolId=str(uuid.uuid4()), files=[], questions=[]), **more)}}
    with open(f"{support}/chats/{record}.jsonl", "w") as f:
        for i, (kind, *a) in enumerate(turns):
            if kind == "you": body = {"user": {"text": a[0], "images": []}}
            elif kind == "says": body = {"text": {"_0": a[0]}}
            elif kind == "edit":
                lines = [dict(kind="added", text=l, number=12 + n) for n, l in enumerate(a[1])] + [dict(kind="removed", text=l, number=12 + n) for n, l in enumerate(a[2])]
                body = call("edit", "Edited " + os.path.basename(a[0]), a[0], verb="Edit", path=a[0], change=dict(path=a[0], isNew=False, lines=lines))
            elif kind == "ran": body = call("command", a[0], a[1], words=a[0], output=a[2])
            else: body = call("write", "Wrote " + os.path.basename(a[0]), a[0], verb="Write", path=a[0], change=dict(path=a[0], isNew=True, lines=[dict(kind="added", text=l, number=n + 1) for n, l in enumerate(a[1].split("\n"))]))
            item = dict(id=str(uuid.uuid4()), date=(at(minutes) - datetime.timedelta(seconds=25 * (len(turns) - i))).timestamp(), body=body, **({"maker": maker} if kind != "you" else {}))
            f.write(json.dumps({"item": item}, ensure_ascii=False) + "\n")


def write(home, ids):
    """Returns the records of Claude's conversations; the other agents' go in a file of their own."""
    support = f"{home}/Library/Application Support/Lanes"; root = f"{support}/projects"
    shop, api = f"{home}/projects/shop", f"{home}/projects/api"
    mine, shared, projects = [], [], []

    def record(project, name, folder, title, minutes, turns, maker="claude", account="Work", id=None, **more):
        id = id or new(); one = dict(id=id, kind="claude", name=name, folder=folder, remoteControl=False, browserControl=False, createdAt=iso(minutes + 90), lastStartedAt=iso(minutes), running=False,
                                     project=project, **({"autoTitle": title} if more.get("leads") else {"customTitle": title}), **more)
        if maker == "claude":
            mine.append(dict(one, accountId=ids[account], conversationId=claude_file(home, account, folder, title, minutes, turns)))
        else:
            chat_log(support, id, maker, minutes, turns)
            shared.append(dict(one, accountId=LANES[maker], conversationId="", maker=maker, threads={}))
        return id

    def project(id, files, instructions, notes, **about):
        folder = f"{root}/{id}"
        for d in ("memory", "files", "work"): os.makedirs(f"{folder}/{d}", exist_ok=True)
        if instructions: open(f"{folder}/instructions.md", "w").write(instructions)
        if notes: open(f"{folder}/memory/MEMORY.md", "w").write("".join(f"- [{t}]({n}): {w}\n" for n, t, w, _ in notes))
        for n, t, w, text in notes: open(f"{folder}/memory/{n}", "w").write(f"# {t}\n\n{text}\n")
        for i, (name, content) in enumerate(files.items()):
            path = f"{folder}/files/{name}"; open(path, "wb").write(content if isinstance(content, bytes) else content.encode())
            os.utime(path, (at(200 + 700 * i).timestamp(),) * 2)
        projects.append(dict(dict(id=id, archived=False, coordinates=True, folders=[], ownCopies=True, reports=True, startsFreely=True, paused=False, lead={"maker": "claude"}, worker={"maker": "claude"}), **about))

    # A shop's checkout, with two folders of code.
    fast = new(); files = f"{root}/{fast}/files"
    where = "# Where the time goes\n\nMeasured on a mid-range phone over 4G, twenty runs each.\n\n| Step | Before | Now |\n|:--|--:|--:|\n| Open the cart | 0.9 s | 0.9 s |\n| **Prices** | **2.6 s** | 2.6 s |\n| Address | 1.5 s | 1.5 s |\n| Pay | 0.7 s | 0.7 s |\n\nPrices are asked for one at a time, once for each line. That's most of the wait.\n"
    measure = record(fast, "p-measure", shop, "Measure where the time goes", 14, [you("Measure each step of the checkout on a slow phone and write up where the time goes."), ran("Run the checkout twenty times", "npm run measure -- --runs 20", "20 runs, median 5.7 s"),
        wrote(f"{files}/Where the time goes.md", where), says("**Prices take 2.6 of the 5.7 seconds.** They're asked for one at a time, once for each line of the cart.\n\nThe write-up is in the project's files, with a table for each step.")], maker="codex", unread=True)
    cache = record(fast, "p-cache", api, "Ask for all prices at once", 6, [you("The cart asks for prices one line at a time. Make it one request, and keep the answer for a minute."),
        edit(f"{api}/src/prices.ts", ["export async function prices(ids: string[]) {", "  const key = ids.sort().join(',')", "  return cached(key, 60, () => db.prices.many(ids))", "}"], ["export const price = (id: string) => db.prices.one(id)"]),
        edit(f"{api}/src/routes.ts", ["app.get('/prices', many)"], ["app.get('/price/:id', one)"]), ran("Run the price tests", "npm test -- prices", "9 passed"), says("One request for the whole cart now, kept for a minute. On the test cart that's **2.6 s down to 0.3 s**.")])
    pictures = record(fast, "p-pictures", shop, "Shrink the product pictures", 41, [you("The product pictures in the cart are far larger than they're shown. Fix that."),
        edit(f"{shop}/src/images.ts", ["export const cartSize = 160", "export const sized = (url: string, w = cartSize) => `${url}?w=${w * 2}&f=avif`"], ["export const sized = (url: string) => url"]), edit(f"{shop}/src/CartLine.tsx", ["<img src={sized(line.picture)} width={160} height={160} />"], ["<img src={line.picture} />"]),
        says("Pictures in the cart come at 320 px in AVIF instead of full size: **1.8 MB down to 90 KB** for a cart of six.")], maker="google")
    opinion = record(fast, "p-opinion", api, "Second opinion on the cart query", 95, [you("Read the cart query and tell me what you'd change. Don't change anything."), says("The query is fine. What costs you is that it runs once per line, and `cart_lines.cart_id` has no index.\n\n1. Ask for all lines at once\n2. Add the index before the sale, not during it")], maker="grok")
    script = record(fast, "p-script", shop, "Drop the old payment script", 22, [you("The old payment script still loads on every page. Take it out if nothing needs it."), ran("Look for anything that uses it", "grep -rn legacyPay src", "src/pay.ts:3"), says("Only `src/pay.ts` still names it, and that code is never reached. I'll take both out.")])
    record(fast, "p-pages", shop, "List the slowest pages", 60 * 30, [you("Which pages are the slowest?"), says("The cart, the address page and search, in that order.")], maker="codex", resolved=True)
    # What the chats made to be looked at, as files with an age.
    def made(path, content, minutes):
        os.makedirs(os.path.dirname(path), exist_ok=True); open(path, "wb").write(content if isinstance(content, bytes) else content.encode()); os.utime(path, (at(minutes).timestamp(),) * 2)
        return path
    forms, compared, plan, customers = f"{shop}/drafts/Two payment forms.html", f"{shop}/drafts/before-after.html", f"{shop}/drafts/Sale week, hour by hour.html", f"{files}/What changes for customers.md"
    two = web_page("Two payment forms", "<p>The same steps, asked in two ways.</p><div class=row><section><b>A</b>Everything on one page. Six fields, one button.</section><section><b>B</b>One question at a time. Slower to read, fewer mistakes.</section></div>")
    faster = web_page("Checkout, before and after", "<p>The median of twenty runs on a mid-range phone.</p><section><b>5.7 s to 1.4 s</b><i style='width:92%'></i><i style='width:23%'></i></section><section>Prices, pictures and one script less.</section>", "dark")
    week = web_page("Sale week, hour by hour", "<p>What happens when, and who watches.</p><section><b>Thursday</b>Load test at 22:00, with ten times the usual orders.</section><section><b>Friday</b>Nothing goes out after noon.</section>", "warm")
    told = "# What changes for customers\n\nCheckout is quicker from today. Here's what they'll see.\n\n- Prices come up at once, for the whole cart\n- Pictures look the same and load sooner\n- The old payment window is gone\n\nNothing changes for orders that were placed already.\n"
    for path, content, minutes in ((forms, two, 33), (compared, faster, 9), (plan, week, 60 * 3), (customers, told, 60 * 5)): made(path, content, minutes)
    record(fast, "p-forms", shop, "Compare two payment forms", 33, [you("Draft two ways to ask for the card, and put them side by side."), wrote(forms, two), says("Both are on one page, with the real fields.\n\nWhich one should I build, A or B?")], maker="google", unread=True)
    record(fast, "p-page", shop, "Before and after, on one page", 9, [you("Make one page that shows the checkout before and after."), wrote(compared, faster), published("Checkout, before and after", compared, "5f1c7a2e-demo"),
        says("The page is ready: **5.7 seconds before, 1.4 now**, with what made the difference.")], unread=True)
    record(fast, "p-week", shop, "Plan the sale week", 60 * 3, [you("Plan the week of the sale, hour by hour."), wrote(plan, week), says("The plan is on one page.\n\nSay go and I'll set up the load test for Thursday night.")])
    record(fast, "p-support", shop, "Tell support what changes", 60 * 5, [you("Write what changes for customers, for the support team."), wrote(customers, told), says("It's in the project's files, on half a page. Tell me who should get it.")], maker="grok")
    record(fast, "p-index", api, "Index the cart lines", 60 * 7, [you("Get the index on cart_lines ready."), edit(f"{api}/db/0042_cart_lines.sql", ["create index concurrently cart_lines_cart_id on cart_lines (cart_id);"], []), says("The migration is ready, and takes about 40 seconds on a copy of the data.\n\nShould it go in tonight?")], maker="codex")
    record(fast, "p-coupon", shop, "Coupons with two discounts", 60 * 9, [you("A coupon is taken off twice when there's a sale price. Find out why."), says("It's counted in the cart and again in the order. I can take it out of either.\n\nWhich total should win?")])
    record(fast, "p-links", api, "Keep the old cart links working", 60 * 11, [you("Do the links from our emails still open the cart?"), says("They do, except the ones from before March.\n\nWant me to send those to the new address too?")], maker="codex")
    for name, folder, title, hours, asked, answer, maker in (("p-fonts", shop, "Fonts load twice", 8, "Why do the fonts load twice?", "Two stylesheets asked for them. One does now.", "claude"), ("p-tablet", shop, "The cart on a tablet", 13, "Check the cart on a tablet.", "It fits, and the total stays in view.", "google"),
                                                          ("p-safari", shop, "Safari asks for the card twice", 19, "Safari asks for the card twice.", "Its own autofill opened a second form. It's off for that field.", "claude"), ("p-states", api, "Shorter names for order states", 26, "Suggest shorter names.", "Placed, paid, packed, sent and done.", "grok"),
                                                          ("p-taxes", api, "Taxes for Jordan and the Gulf", 44, "Check the tax rates.", "All six are right for this year.", "codex"), ("p-empty", shop, "What an empty cart says", 50, "Write a line for the empty cart.", "“Nothing here yet. The coffee is this way.”", "claude")):
        record(fast, name, folder, title, 60 * hours, [you(asked), says(answer)], maker=maker)
    budget = made(f"{files}/Budget before the sale.pdf", pdf("Budget before the sale", ["Load test: 40 dollars, once.", "Faster database for the week: 180 dollars.", "Pictures: nothing, they are smaller now.", "In all: 220 dollars."]), 60 * 16)
    lead = new()
    record(fast, "p-lead", shop, "Faster checkout", 5, [you("Checkout feels slow on phones, and the winter sale is in three weeks. Find out where the time goes and fix what's worth fixing."),
        says("I'll have it measured first, and look at the two things I can already see: how prices are asked for, and the size of the pictures."),
        started("Measure where the time goes", "Measure each step of the checkout on a slow phone and write up where the time goes.", measure), started("Shrink the product pictures", "The product pictures in the cart are far larger than they're shown.", pictures),
        says("Two chats are on it: Codex measures, Gemini takes the pictures."), you("Good. Get a second opinion on the cart query too, and get rid of that old payment script."),
        started("Second opinion on the cart query", "Read the cart query and say what you'd change.", opinion), started("Drop the old payment script", "Take out the old payment script if nothing needs it.", script),
        added("Budget before the sale.pdf", budget),
        news((measure, "Measure where the time goes", "finished", "1 file changed (+13)", "Prices take 2.6 of the 5.7 seconds."), (opinion, "Second opinion on the cart query", "finished", "", "The query is fine.")),
        says("Prices are most of the wait: **2.6 of 5.7 seconds**. They're asked for one at a time, once for each line of the cart. Grok says the query itself is fine.\n\nI've started a chat to ask for all of them at once."),
        started("Ask for all prices at once", "Make it one request, and keep the answer for a minute.", cache), you("Which of these can go out before Friday?"),
        news((pictures, "Shrink the product pictures", "finished", "2 files changed (+3 −2)", "1.8 MB down to 90 KB for a cart of six.")),
        says("The pictures can go out today: a cart of six went from **1.8 MB to 90 KB**, and nothing looks different.\n\n- **Prices:** ready once the tests pass, so tomorrow.\n- **Old payment script:** wait for your yes in that chat.\n- **The index:** tonight, if you say so. It's quiet after ten.\n\nThe rest is better after the sale.")], id=lead, leads=True, pinned=False)
    project(fast, {"Speed budget.md": "# Speed budget\n\nThe whole checkout in **under a second** on a mid-range phone over 4G.\n\n- Opening the cart: 200 ms\n- Prices: 150 ms\n- Address: 300 ms\n- Pay: 300 ms\n", "Where the time goes.md": where,
                   "slow orders.csv": "order,seconds,lines\n" + "".join(f"{1040 + i},{3.1 + (i * 7 % 40) / 10:.1f},{1 + i % 9}\n" for i in range(24)), "checkout before.png": png(480, 300, bars)},
            "Get the checkout under a second on a slow phone before the winter sale, in the shop and api folders.\n\n## How to work\n- Branch from `main`, one piece of work each.\n- Measure before and after with `npm run measure`, and give both numbers.\n- Run `npm test` before you call it done.\n\n## Ask me first\n- Before anything that changes what a customer sees.\n- Before touching the payment provider's settings.\n",
            [("rounding.md", "Totals round once", "at the end, never per line", "Add the exact amounts and round **once**, at the end. Rounding each line made orders a cent off."),
             ("sale.md", "The sale starts on 15 January", "nothing risky after the 12th", "Nothing that could break the checkout goes out after 12 January."),
             ("phone.md", "Measure on the slow phone", "4G, mid-range, twenty runs", "A laptop says everything is fast. Use the `slow-phone` profile, twenty runs, and give the median.")],
            pinned=True, name="Faster checkout", goal="Checkout in under a second on a slow phone, before the winter sale", symbol="cart", color="teal", folders=[shop, api], createdAt=iso(60 * 24 * 6), conversation=lead,
            worker={"maker": "claude", "account": ids["Work"]}, lead={"maker": "claude", "account": ids["Work"]})

    # A cookbook, with no code at all.
    book = new(); files, work = f"{root}/{book}/files", f"{root}/{book}/work"
    recipes = "name,serves,minutes,chapter\n" + "".join(f"{n},{s},{m},{c}\n" for n, s, m, c in (("Red lentil soup", 4, 35, "Soups"), ("Roast tomato soup", 4, 50, "Soups"), ("Freekeh with chicken", 6, 90, "Mains"), ("Maqluba", 8, 120, "Mains"), ("Warm fattoush", 4, 20, "Salads"), ("Date and orange cake", 10, 70, "Sweets"), ("Sahlab", 2, 10, "Drinks")))
    soups = record(book, "b-soups", work, "Rewrite the soup chapter", 190, [you("Rewrite the soup chapter in our tone of voice."), wrote(f"{files}/Chapter 2, soups.md", "# Soups\n\nStart with the onions, and don't hurry them.\n\n## Red lentil soup\n\nServes four, in about 35 minutes.\n\n1. Soften two onions in olive oil until they're sweet.\n2. Add the lentils, cumin and a litre of water.\n3. Simmer for 25 minutes, then finish with lemon.\n"),
        says("The chapter is rewritten: shorter steps, and each recipe opens with why you'd make it. It's in the project's files.")], account="Personal", unread=True)
    names = record(book, "b-names", work, "أسماء الفصول بالعربي", 260, [you("اقترح أسماء دافئة لفصول الكتاب بالعربي"), says("هذه أسماء مقترحة للفصول:\n\n- **الشوربات**: دفء البداية\n- **الأطباق الرئيسية**: لمّة العائلة\n- **الحلويات**: مسك الختام")], maker="google")
    cost = record(book, "b-cost", work, "What similar books cost", 60 * 20, [you("What do cookbooks like ours sell for?"), says("Between $28 and $40 for a hardcover of this size. Most sit at **$35**.")], maker="grok")
    lead = new()
    record(book, "b-lead", work, "Winter cookbook", 180, [you("We have forty family recipes for a winter cookbook. The printer wants everything in March."), says("Then the writing should be done by mid February. I'd start with one chapter, so we agree on the tone before the rest."),
        started("Rewrite the soup chapter", "Rewrite the soup chapter in the tone of voice in the files.", soups), started("أسماء الفصول بالعربي", "Warm Arabic names for the chapters.", names), started("What similar books cost", "Find what similar cookbooks sell for.", cost),
        says("The soup chapter is ready to read. If the tone is right, I'll do the other four the same way.")], account="Personal", id=lead, leads=True)
    project(book, {"Recipes.csv": recipes, "Tone of voice.md": "# Tone of voice\n\nLike a grandmother who's busy: warm, short, and sure of herself.\n\n- Say *why* before *how*\n- No “simply” and no “just”\n", "Chapter 2, soups.md": "# Soups\n\nStart with the onions, and don't hurry them.\n", "Cover idea.png": png(360, 480, cover)},
            "A family cookbook: forty winter recipes, in English with Arabic chapter names.\n\n- Follow the tone of voice in the files.\n- Metric first, cups in brackets.\n- Every recipe says how many it serves and how long it takes.\n",
            [("printer.md", "The printer's dates", "text by 20 February, pictures by 1 March", "Text by 20 February, pictures by 1 March. After that every change costs."), ("salt.md", "Less salt than the originals", "a third less, everywhere", "Use a third less salt than the family's own versions.")],
            name="Winter cookbook", goal="Forty family recipes, written and photographed, at the printer in March", symbol="fork.knife", color="orange", createdAt=iso(60 * 24 * 11), conversation=lead,
            worker={"maker": "claude", "account": ids["Personal"]}, lead={"maker": "claude", "account": ids["Personal"]})
    project(new(), {}, "", [], name="House hunt", goal="Three bedrooms, near the school", symbol="house", color="green", createdAt=iso(60 * 24 * 90), archived=True, coordinates=False)

    json.dump(dict(version=1, projects=projects), open(f"{root}/projects.json", "w"), ensure_ascii=False)
    json.dump(shared, open(f"{support}/shared-sessions.json", "w"), ensure_ascii=False)
    json.dump([dict(id=new(), accountId=ids["Work"], folder=shop, message="Measure the checkout again and compare it with yesterday", days=[2, 3, 4, 5, 6], hour=9, minute=0, ownCopy=False, isOn=True, lastRun=iso(1), createdAt=iso(60 * 48), project=fast)], open(f"{support}/schedules.json", "w"))
    return mine
