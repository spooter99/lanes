#!/usr/bin/env python3
"""The demo home (make-home.py) with as much in it as someone who uses Lanes all day has: about 110
conversations and terminals, one of them very long, and eight empty projects (p1 to p8) to start in.
Usage: make-big-home.py FOLDER [LONG]   (LONG: records in the longest conversation, 6000 unless given)"""
import datetime, json, os, re, subprocess, sys, uuid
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
json.dump(records, open(f"{support}/sessions.json", "w"))
print(f"{home}: {len(records)} conversations and terminals")
