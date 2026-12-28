"""Temporary: which rule keeps the environment of other programs out on macOS?"""
import ctypes, subprocess, sys, os
if len(sys.argv) == 1:
    other = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"], env={**os.environ, "X": "agt_secret"})
    base = '(version 1)(deny default)(import "bsd.sb")(allow file-read* process-exec* file-map-executable (subpath "/"))'
    bare = '(version 1)(deny default)(allow file-read* process-exec* file-map-executable (subpath "/"))'
    for name, rules in {
        "allow all": "(version 1)(allow default)",
        "bsd": base,
        "bsd no sysctl": base + "(deny sysctl*)",
        "bsd no process-info": base + "(deny process-info*)",
        "bsd neither": base + "(deny sysctl*)(deny process-info*)",
        "bare": bare,
        "bare with sysctl": bare + "(allow sysctl-read)",
        "bare with self": bare + "(allow sysctl-read)(allow process-info* (target self))",
        "all but procargs": '(version 1)(allow default)(deny sysctl-read (sysctl-name-prefix "kern.proc"))',
        "all but process-info": "(version 1)(allow default)(deny process-info* (target others))",
        "all but syscall sysctl": "(version 1)(allow default)(deny syscall-unix (syscall-number SYS_sysctl))",
        "all but syscall 202": "(version 1)(allow default)(deny syscall-unix (syscall-number 202))",
        "all but syscall 202 kill": "(version 1)(allow default)(deny (with no-report) syscall-unix (syscall-number 202))",
    }.items():
        done = subprocess.run([sys.executable, __file__, str(other.pid), rules], capture_output=True, text=True)
        print(f"{name:26} exit {done.returncode} {done.stdout.strip()} {done.stderr.strip()[-160:]!r}", flush=True)
    other.kill()
    sys.exit()
c = ctypes.CDLL(None, use_errno=True); problem = ctypes.c_char_p()
c.sandbox_init.argtypes = [ctypes.c_char_p, ctypes.c_uint64, ctypes.POINTER(ctypes.c_char_p)]
if c.sandbox_init(sys.argv[2].encode(), 0, ctypes.byref(problem)): sys.exit(f"rules: {problem.value}")
def read(*name):
    size, data = ctypes.c_size_t(1 << 20), ctypes.create_string_buffer(1 << 20)
    bad = c.sysctl((ctypes.c_int * len(name))(*name), len(name), data, ctypes.byref(size), None, 0)
    return f"refused {ctypes.get_errno()}" if bad else ("SECRET" if b"agt_secret" in data.raw else f"{size.value} bytes")
def name(text):
    size, data = ctypes.c_size_t(1 << 20), ctypes.create_string_buffer(1 << 20)
    bad = c.sysctlbyname(text, data, ctypes.byref(size), None, 0)
    return f"refused {ctypes.get_errno()}" if bad else "ok"
print("environment:", read(1, 49, int(sys.argv[1])), "| old:", read(1, 38, int(sys.argv[1])), "| list:", read(1, 14, 0), "| ostype:", read(1, 1), "| hw.memsize:", name("hw.memsize"))
