#!/usr/bin/env python3
"""The demo home (make-home.py) with as much in it as someone who uses Lanes all day has: about 110
conversations and terminals, one of them very long, and eight empty folders (p1 to p8) to start in. Beside them, three
chats with other agents of 5,000 items each (x1 to x3), and a project, Everything, with twelve chats (e1 to e12).
Usage: make-big-home.py FOLDER [LONG]   (LONG: records in the longest conversation, 6000 unless given)"""
import datetime, json, os, re, subprocess, sys, uuid
from projects import LANES, chat_log
home = os.path.realpath(sys.argv[1]); here = os.path.dirname(os.path.abspath(__file__)); longest = int(sys.argv[2]) if len(sys.argv) > 2 else 6000
subprocess.run([sys.executable, f"{here}/make-home.py", home], check=True)
support = f"{home}/Library/Application Support/Lanes"
accounts = json.load(open(f"{support}/accounts.json"))["accounts"]; records = json.load(open(f"{support}/sessions.json"))
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
for n in range(1, 9): os.makedirs(f"{home}/projects/p{n}")
page = open(f"{here}/receipt.html").read()
for n in range(1, 9): open(f"{home}/projects/p{n}/receipt.html", "w").write(page)
for n in range(100):
    account, folder = accounts[n % len(accounts)], f"{home}/projects/" + ("shop", "api", "notes", "habit-app")[n % 4]
    at = now - datetime.timedelta(minutes=90 + n * 61); conversation = str(uuid.uuid4()); parent = None
    d = account["folder"]["custom"]["path"] + "/projects/" + re.sub(r"[^A-Za-z0-9]", "-", folder); os.makedirs(d, exist_ok=True); f = f"{d}/{conversation}.jsonl"
    with open(f, "w") as out:
        for i in range(longest if n == 0 else 12 + n % 40):
            steps = [{"type": "tool_use", "id": f"t{n}-{i}", "name": "Bash", "input": {"command": f"npm test -- {i}", "description": "Run the tests"}}]
            kind, content, extra = (("user", f"Question {i}: why is the total a cent off?", {}) if i % 8 == 0 else ("assistant", steps, {}) if i % 8 in (1, 3, 5)
                else ("user", [{"type": "tool_result", "tool_use_id": f"t{n}-{i - 1}", "content": "ok"}], {"toolUseResult": {"stdout": "passed\n" * 40, "stderr": ""}}) if i % 8 in (2, 4, 6)
                else ("assistant", [{"type": "text", "text": f"## Part {i}\n\nEach line was rounded **before** they were added, so `{i}` came out a cent off.\n\n- one\n- two\n\n```ts\nconst sum = lines.reduce((a, l) => a + l.price, 0)\n```\n\n| Order | Total |\n|:--|--:|\n| {i} | 24.50 |"}], {}))
            u = str(uuid.uuid4()); out.write(json.dumps(dict(parentUuid=parent, cwd=folder, type=kind, uuid=u, timestamp=at.strftime("%Y-%m-%dT%H:%M:%SZ"), message=dict(role=kind, content=content), **extra)) + "\n"); parent = u
        out.write(json.dumps(dict(type="ai-title", aiTitle=f"Conversation {n + 1}")) + "\n")
    os.utime(f, (at.timestamp(),) * 2)
    records.append(dict(id=str(uuid.uuid4()).upper(), kind="claude", accountId=account["id"], name=f"b{n + 1}", folder=folder, conversationId=conversation, remoteControl=True, browserControl=False,
                        createdAt=at.strftime("%Y-%m-%dT%H:%M:%SZ"), lastStartedAt=at.strftime("%Y-%m-%dT%H:%M:%SZ"), running=False))
# Other agents' chats: a question, some steps and an answer, again and again.
shared = json.load(open(f"{support}/shared-sessions.json")); projects = json.load(open(f"{support}/projects/projects.json")); everything = str(uuid.uuid4()).upper()
def turns(items):
    for i in range(items // 8):
        yield ("you", f"Question {i}: why is the total a cent off?")
        for n in range(5): yield ("edit", f"{home}/projects/shop/src/part{(i + n) % 40}.ts", ["const sum = lines.reduce((a, l) => a + l.price, 0)"] * 4, ["round(l.price)"] * 2) if n % 3 == 2 else ("ran", "Run the tests", f"npm test -- {i}.{n}", "passed\n" * 40)
        yield ("says", f"## Part {i}\n\nEach line was rounded **before** they were added, so `{i}` came out a cent off.\n\n- one\n- two\n\n```ts\nconst sum = lines.reduce((a, l) => a + l.price, 0)\n```\n\n| Order | Total |\n|:--|--:|\n| {i} | 24.50 |")
        yield ("says", "Every test passes.")
def talk(name, title, maker, items, minutes, **more):
    id = str(uuid.uuid4()).upper(); chat_log(support, id, maker, minutes, list(turns(items)))
    shared.append(dict(id=id, kind="claude", name=name, folder=f"{home}/projects/shop", remoteControl=False, browserControl=False, createdAt=(now - datetime.timedelta(minutes=minutes + 60)).strftime("%Y-%m-%dT%H:%M:%SZ"),
                       lastStartedAt=(now - datetime.timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%SZ"), running=False, customTitle=title, accountId=LANES[maker], conversationId="", maker=maker, threads={}, **more))
    return id
for n, maker in enumerate(("codex", "grok", "google"), 1): talk(f"x{n}", f"A long one with {maker}", maker, 5000, 40 + n)
for n in range(1, 13): talk(f"e{n}", f"Piece of work {n}", ("codex", "grok", "google")[n % 3], 160, 70 + n, project=everything)
place = f"{support}/projects/{everything}"
for d in ("memory", "files", "work"): os.makedirs(f"{place}/{d}", exist_ok=True)
projects["projects"].append(dict(id=everything, archived=False, coordinates=False, folders=[f"{home}/projects/shop"], ownCopies=False, reports=True, startsFreely=True, paused=False, lead={"maker": "codex"}, worker={"maker": "codex"},
                                 name="Everything", goal="All of it at once", symbol="tray.full", color="blue", createdAt="2026-01-01T09:00:00Z"))
json.dump(projects, open(f"{support}/projects/projects.json", "w"), ensure_ascii=False); json.dump(shared, open(f"{support}/shared-sessions.json", "w"), ensure_ascii=False)
json.dump(records, open(f"{support}/sessions.json", "w"))
print(f"{home}: {len(records) + len(shared)} conversations and terminals")
