#!/usr/bin/env python3
"""Tries lanes-keeper for real: windows that come and go, output nobody watches, exit codes, sizes.
Usage: test_keeper.py PATH/TO/lanes-keeper"""
import fcntl, os, pty, select, signal, struct, sys, tempfile, termios, time
keeper = os.path.abspath(sys.argv[1]); base = tempfile.mkdtemp(prefix="keeper-"); os.chmod(base, 0o700)
class Window:
    """What Lanes is to the keeper: a terminal with lanes-keeper running in it."""
    def __init__(self, *arguments, cwd=None, cols=90):
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            if cwd: os.chdir(cwd)
            time.sleep(0.05); os.execv(keeper, [keeper, *arguments])
        self.size(cols); self.text = b""
    def size(self, cols, rows=30): fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    def until(self, wanted, seconds=5):
        end = time.time() + seconds
        while wanted not in self.text and time.time() < end:
            if select.select([self.fd], [], [], 0.05)[0]:
                try: self.text += os.read(self.fd, 65536)
                except OSError: break
        assert wanted in self.text, f"waited for {wanted!r}, got …{self.text[-300:]!r}"
    def type(self, text): os.write(self.fd, text)
    def vanish(self): os.kill(self.pid, signal.SIGKILL); os.waitpid(self.pid, 0); os.close(self.fd)
    def code(self, seconds=5):
        end = time.time() + seconds
        while time.time() < end:
            if select.select([self.fd], [], [], 0.02)[0]:
                try: self.text += os.read(self.fd, 65536)
                except OSError: pass
            done, status = os.waitpid(self.pid, os.WNOHANG)
            if done: return os.waitstatus_to_exitcode(status)
        raise AssertionError("still running")
def alive(pid):
    try: os.kill(pid, 0); return True
    except ProcessLookupError: return False
def pids(key): return tuple(map(int, open(f"{base}/{key}.pid").read().split()))

# A program outlives the window it was started in, killed outright; a new one sees it and types to it.
program = "printf '\\033[?2004h\\033[?1000h\\033[>5u\\033]7501;state=idle\\007READY\\n'; while read -r x; do echo \"got $x in $(pwd) at $(stty size)\"; [ \"$x\" = bye ] && exit 7; done"
work = os.path.realpath(tempfile.mkdtemp()); a = Window("run", base, "one", "/bin/bash", "-c", program, cwd=work)
a.until(b"READY"); program_pid, keeper_pid = pids("one"); a.type(b"hello\r"); a.until(f"got hello in {work} at 30 90".encode())
a.vanish(); time.sleep(0.3); assert alive(program_pid) and alive(keeper_pid)
b = Window("attach", base, "one", cols=120); b.until(b"got hello"); b.until(b"\x1b[?2004h"); b.until(b"\x1b[?1000h"); b.until(b"state=idle"); b.type(b"again\r"); b.until(b"at 30 120")
# A second window takes over; the first closes by itself, and the program doesn't mind.
c = Window("attach", base, "one"); c.until(b"got again"); assert b.code() == 0; assert alive(program_pid)
c.size(70); time.sleep(0.2); c.type(b"bye\r"); c.until(b"at 30 70"); assert c.code() == 7
time.sleep(0.2); assert not alive(program_pid) and not alive(keeper_pid); assert os.listdir(base) == []

# A lot of output with no window doesn't stop the program, and modes set long ago still come back.
d = Window("run", base, "two", "/bin/bash", "-c", "printf '\\033[?1006h\\033[>3u'; sleep 0.4; seq 1 200000; echo FINISHED; sleep 30")
d.until(b"\x1b[?1006h"); d.vanish(); time.sleep(2.0); e = Window("attach", base, "two"); e.until(b"FINISHED"); e.until(b"\x1b[?1006h"); e.until(b"\x1b[>3u"); assert b"\n150000\r" not in e.text
# Hanging the program up ends it, and the window with it.
os.kill(pids("two")[0], signal.SIGHUP); assert e.code() == 128 + signal.SIGHUP

# Fast output reaches a window whole and in order.
f = Window("run", base, "three", "/bin/bash", "-c", "seq 1 300000; exit 0"); f.code(20)
numbers = [int(x) for x in f.text.split() if x.isdigit()]; assert numbers == list(range(1, 300001)), len(numbers)

# A long paste arrives whole, also when the program writes more than it reads.
busy = "import os,tty\ntty.setraw(0); os.write(1,b'READY'); got=0\nwhile True:\n b=os.read(0,65536); got+=len(b); os.write(1,b'x'*4000)\n if b'Z' in b: break\nos.write(1,b'\\nGOT %d.'%got)"
h = Window("run", base, "paste", "/usr/bin/python3", "-c", busy); h.until(b"READY"); os.set_blocking(h.fd, False); left = b"a" * 200000 + b"Z"; end = time.time() + 20
while left and time.time() < end:
    try: left = left[os.write(h.fd, left[:4096]):]
    except BlockingIOError: pass
    if select.select([h.fd], [], [], 0.001)[0]: h.text += os.read(h.fd, 65536)
h.until(b"GOT 200001.", 20); h.code()

# A window that comes back sees what was drawn, without old questions to the terminal, old news or the clipboard:
# a terminal would answer those again, as if the person had typed it.
i = Window("run", base, "again", "/bin/bash", "-c", "printf 'A\\033[c\\033[6n\\033[>0q\\033[?uB\\033[31mC\\033]52;c;aGk=\\007\\033]7501;state=blocked\\007D\\033]11;?\\033\\\\E\\033P+q544e\\033\\\\F\\033]7501;state=idle\\007\\033[<-9999uG'; sleep 20")
i.until(b"G"); i.vanish(); time.sleep(0.2); j = Window("attach", base, "again"); j.until(b"state=idle"); assert b"AB\x1b[31mCDEF" in j.text and b"blocked" not in j.text, j.text
os.kill(pids("again")[0], signal.SIGHUP); j.code()

# A program that ends with no window leaves nothing behind; there's nothing to attach to after.
g = Window("run", base, "four", "/bin/sh", "-c", "echo up; sleep 0.6"); g.until(b"up"); g.vanish(); time.sleep(1.2); assert os.listdir(base) == []
assert Window("attach", base, "four").code() == 125
assert Window("run", base, "five", "/no/such/program").code() == 127
# However quickly it ends, and however busy the Mac: the window hears how, and its last words.
# A few at a time, each closed after: the Mac has only so many terminals, and people's sessions need them.
for _ in range(12):
    quick = [Window("run", base, f"quick{n}", "/bin/sh", "-c", "echo last words; exit 9") for n in range(6)]
    assert [w.code(10) for w in quick] == [9] * 6
    assert all(b"last words" in w.text for w in quick), [w.text for w in quick]
    for w in quick: os.close(w.fd)
assert os.listdir(base) == []
# Not in a folder others can read, and no key that's a path.
os.chmod(base, 0o755); assert Window("run", base, "six", "/bin/sleep", "5").code() == 125; os.chmod(base, 0o700)
assert Window("attach", base, "../x").code() == 2
os.rmdir(base); os.rmdir(work); print("lanes-keeper: all good")
