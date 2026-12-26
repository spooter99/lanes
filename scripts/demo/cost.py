#!/usr/bin/env python3
"""What a running program costs this Mac, measured from outside: nothing in it is slowed down for it.

    cost.py PID [SECONDS] [WORDS…]     one line: processor (100% is one core), the programs it started and that ended
                                       meanwhile, wakings, memory, threads, open files, and what it wrote to disk

The work done (M is millions of instructions a second) hardly changes with how busy the Mac is, so compare that."""
import ctypes, sys, time
lib = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
NAMES = """user system idle_wakes wakes pageins wired resident footprint start exit child_user child_system child_idle_wakes child_wakes child_pageins child_elapsed read written
           q_default q_maintenance q_background q_utility q_legacy q_initiated q_interactive billed serviced logical_writes most_footprint instructions cycles""".split()

class Usage(ctypes.Structure): _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in NAMES] + [("rest", ctypes.c_uint64 * 24)]
class Timebase(ctypes.Structure): _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]
base = Timebase(); lib.mach_timebase_info(ctypes.byref(base)); TICK = base.numer / base.denom / 1e9

def look(pid):
    usage = Usage()
    if lib.proc_pid_rusage(pid, 4, ctypes.byref(usage)) != 0: sys.exit(f"{pid} isn't there")
    return usage

def threads(pid):
    info = (ctypes.c_uint8 * 96)()  # struct proc_taskinfo: six 64-bit numbers, then 32-bit ones; the tenth is how many threads there are
    return ctypes.cast(info, ctypes.POINTER(ctypes.c_int32))[21] if lib.proc_pidinfo(pid, 4, ctypes.c_uint64(0), info, 96) == 96 else 0

def files(pid):
    room = (ctypes.c_uint64 * 8192)()
    return max(0, lib.proc_pidinfo(pid, 1, ctypes.c_uint64(0), room, 65536) // 8)

def measure(pid, seconds):
    a, at = look(pid), time.time(); time.sleep(seconds); b, took = look(pid), time.time() - at
    def per(*names): return sum(getattr(b, n) - getattr(a, n) for n in names) / took
    return dict(cpu=per("user", "system") * TICK * 100, work=per("instructions") / 1e6, children=per("child_user", "child_system") * TICK * 100, wakes=per("wakes", "idle_wakes"),
                memory=b.footprint / 2**20, most=b.most_footprint / 2**20, threads=threads(pid), files=files(pid), written=per("logical_writes") / 1024)

if __name__ == "__main__":
    pid, seconds = int(sys.argv[1]), float(sys.argv[2]) if len(sys.argv) > 2 else 10
    m = measure(pid, seconds)
    print("{name:<34} {cpu:6.2f}% of a core ({work:6.0f} M), its programs {children:5.1f}%, {wakes:5.0f} wakings/s, {memory:4.0f} MB (most {most:.0f}), {threads} threads, {files} files, {written:.0f} KB/s written"
          .format(name=" ".join(sys.argv[3:]), **m))
