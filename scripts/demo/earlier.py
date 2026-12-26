"""Conversations the stand-ins for Codex, Grok and Antigravity had by themselves, in a terminal or an app of their own,
before Lanes: each in the file its stand-in keeps. Called by make-home.py."""
import base64, json, os, struct, time, uuid, zlib

def png(w=320, h=200):
    rows = b"".join(b"\0" + b"".join(bytes((40 + 150 * x // w, 90 + 60 * y // h, 170)) if 60 < y < 150 and x % 80 < 52 else b"\xf4\xf1\xea" for x in range(w)) for y in range(h))
    part = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return base64.b64encode(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")).decode()

def write(home):
    now = int(time.time()); shop, api, notes = (f"{home}/projects/{p}" for p in ("shop", "api", "notes"))
    def codex(folder, minutes, talk, name=None, source="cli", lost=False):
        """`talk`: for each turn what was said (words, or words and a picture), then what Codex did and answered."""
        at = now - minutes * 60; turns = []
        for n, (said, *work) in enumerate(talk):
            began = at - (len(talk) - n) * 240; words, picture = said if isinstance(said, tuple) else (said, None)
            items = [{"type": "userMessage", "id": f"item-{n}-0", "clientId": None, "content": [{"type": "text", "text": words, "text_elements": []}] + ([{"type": "image", "url": "data:image/png;base64," + picture}] if picture else [])}]
            for i, one in enumerate(work, 1):
                items.append({"type": "agentMessage", "id": f"item-{n}-{i}", "text": one, "phase": None, "memoryCitation": None} if isinstance(one, str) else {"id": f"item-{n}-{i}", **one})
            turns.append({"id": str(uuid.uuid4()), "items": items, "itemsView": "full", "status": "completed", "error": None, "startedAt": began, "completedAt": began + 50, "durationMs": 50000})
        os.makedirs(f"{home}/.codex-stand-in/stand-in-threads", exist_ok=True)
        json.dump({"cwd": folder, "turns": turns, "used": 21000, "name": name, "source": source, "updated": at, "lost": lost}, open(f"{home}/.codex-stand-in/stand-in-threads/{uuid.uuid4()}.json", "w"))
    def ran(folder, line, out, code=0):
        return {"type": "commandExecution", "command": f"/bin/zsh -lc '{line}'", "cwd": folder, "processId": None, "source": "agent", "status": "completed" if code == 0 else "failed", "commandActions": [{"type": "unknown", "command": line}], "aggregatedOutput": out, "exitCode": code, "durationMs": 900}
    codex(api, 95, [("Why do some orders arrive twice?", ran(api, "rg -n retry src", "src/client.ts:12: retry(send)\nsrc/orders.ts:40: retry(create)"),
                     "The client retries when the answer is slow, and the server has no way to tell that it's the same order.\n\n1. Send a key with each order\n2. Keep it for a day on the server, and answer a repeat with the first result"),
                    ("Do that", ran(api, "npm test -- orders", "14 passed"), "Orders carry an `Idempotency-Key` now, and a repeat gets the first answer. **All 14 tests pass.**")], name="Stop orders from arriving twice")
    codex(shop, 60 * 26, [(("The bars in this chart overlap on a phone. Can you fix it?", png()), "The bars had a fixed width. They share what there is now, with at least four points between them.")], source="vscode")
    codex(notes, 60 * 24 * 6, [(f"Update number {n}: which packages are behind?", ran(notes, "npm outdated", "\n".join(f"package-{k}  1.{k}.0  1.{k + n % 5}.2" for k in range(1, 9)), 1), f"{n % 5 + 2} are behind, none of them in a way that breaks anything. I'd take them together.") for n in range(1, 161)], name="Weekly package updates")
    codex(api, 60 * 24 * 12, [("Summarise the changes since the last tag", "Three fixes and a new endpoint for refunds.")], source="exec")
    codex(shop, 60 * 24 * 15, [("Try the new checkout copy", "Tried.")], name="Checkout copy, second try", lost=True)
    def agent(program, folder, minutes, title, talk):
        said = []
        for words, *work in talk:
            said.append({"sessionUpdate": "user_message_chunk", "content": {"type": "text", "text": words}})
            for i, one in enumerate(work):
                said.append({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": one}} if isinstance(one, str) else {"sessionUpdate": "tool_call", "toolCallId": str(uuid.uuid4()), "status": "completed", **one})
        model = ("grok-demo-5", "high") if program == "grok" else ("gemini-demo-pro", "high")
        os.makedirs(f"{home}/.{program}-stand-in", exist_ok=True)
        json.dump({"cwd": folder, "updated": now - minutes * 60, "said": said, "model": model[0], "effort": model[1], "used": 18000, "step": 0, "title": title}, open(f"{home}/.{program}-stand-in/{uuid.uuid4()}.json", "w"))
    def read(path): return {"title": f"Read `{path}`", "kind": "read", "locations": [{"path": path}], "content": [{"type": "content", "content": {"type": "text", "text": "export function total(lines) {…}"}}]}
    agent("grok", shop, 150, "Names for the loyalty program", [("Ten names for a coffee shop's loyalty program, short ones", read(f"{shop}/src/cart.ts"), "1. **Refill**\n2. Regulars\n3. The Tab\n4. Second Cup\n5. Beans\n6. Usual\n7. Warm Seat\n8. Punchcard\n9. Roundtrip\n10. House Blend\n\n*Refill* says what you get, and it's a verb people already use."), ("Which one works in Arabic too?", "**Refill** travels badly. *Beans* works: «حبوب» is short, and it's what's in the cup.")])
    agent("grok", api, 60 * 24 * 3, "Compare three queue libraries", [("Compare three queue libraries for the import", "The import runs once a night, so the simplest one is enough.")])
    agent("agy", notes, 60 * 7, "Turn the interview notes into a summary", [("Turn the interview notes into a one-page summary", "## What people said\n\n- Setting up takes too long\n- They like that it works offline\n- Nobody found the export")])
    agent("agy", shop, 60 * 24 * 9, "Alt texts for the product photos", [("Write alt texts for the product photos", "Written for all 24, each under 90 characters.")])
