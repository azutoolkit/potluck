"""Locks this process in before any training starts: it can read Python and the task's folder, write only to that folder,
open no network connection, and signal nobody. Linux (Landlock and seccomp) and macOS (Seatbelt); no root, nothing to install.

The program that answers chats needs the network. It is locked in the same way otherwise, and cannot reach the local sockets of
other programs, because some of those (Docker's, the desktop's) would do things for it outside.

It cannot be undone, and every process and thread started afterwards is locked in as well."""

from __future__ import annotations

import ctypes
import glob
import json
import os
import platform
import struct
import sys
import threading
import time
from pathlib import Path


class NoSandbox(RuntimeError):
    pass


_libc = ctypes.CDLL(None, use_errno=True)
_CREATE, _ADD_RULE, _RESTRICT = 444, 445, 446  # the Landlock calls, the same number on every architecture
_NO_NEW_PRIVS, _SECCOMP, _DEATH_SIGNAL = 38, 22, 1

_EXECUTE, _WRITE, _READ, _READ_DIR = 1 << 0, 1 << 1, 1 << 2, 1 << 3
_ALL_BY_VERSION = {1: (1 << 13) - 1, 2: (1 << 14) - 1, 3: (1 << 15) - 1, 5: (1 << 16) - 1}
_FILE_ONLY = _EXECUTE | _WRITE | _READ | (1 << 14) | (1 << 15)  # truncate, ioctl

# (audit architecture, number of the socket call)
_MACHINES = {"x86_64": (0xC000003E, 41), "aarch64": (0xC00000B7, 198)}


def _check(result: int, what: str) -> int:
    if result < 0:
        raise NoSandbox(f"{what}: {os.strerror(ctypes.get_errno())}")
    return result


def _landlock_version() -> int:
    return _libc.syscall(_CREATE, None, ctypes.c_size_t(0), 1)


def available() -> str | None:
    """Why there is no sandbox here, or None when there is one."""
    if sys.platform == "darwin":
        return None if hasattr(_libc, "sandbox_init") else "the sandbox needs Seatbelt, which this macOS does not have"
    if sys.platform != "linux":
        return "the sandbox needs Linux or macOS"
    if platform.machine() not in _MACHINES:
        return f"the sandbox does not know {platform.machine()} processors"
    if _landlock_version() < 3:
        return "the sandbox needs Linux 6.2 or newer with Landlock turned on"
    return None


def _readable() -> list[str]:
    import potluck

    places = {sys.prefix, sys.base_prefix, sys.exec_prefix, str(Path(potluck.__file__).resolve().parent)}
    places |= {"/usr", "/lib", "/lib64", "/bin", "/etc/ld.so.cache", "/etc/localtime", "/sys", "/dev/urandom"}
    # Of /proc only what is about the machine and this process: the rest shows other programs and their secrets.
    places |= {f"/proc/{os.getpid()}", *(f"/proc/{name}" for name in ("cpuinfo", "meminfo", "stat", "filesystems", "devices", "driver"))}
    home = Path.home().resolve()
    # A Python right in the home folder must not open the whole of it.
    return [place for place in places if os.path.exists(place) and Path(place).resolve() not in (home, *home.parents)]


def _devices() -> list[str]:
    return ["/dev/null", *glob.glob("/dev/nvidia*"), *glob.glob("/dev/dri"), *glob.glob("/dev/kfd")]


def _for_network() -> list[str]:
    """What it takes to find a name and to check a certificate."""
    names = ("resolv.conf", "hosts", "nsswitch.conf", "gai.conf", "ssl", "ca-certificates", "pki")
    return [f"/etc/{name}" for name in names if os.path.exists(f"/etc/{name}")]


def _files(folder: Path, more: list[str]) -> None:
    version = _landlock_version()
    everything = _ALL_BY_VERSION[max(known for known in _ALL_BY_VERSION if known <= version)]
    # From version 6 on, no signals and no abstract sockets to the outside either.
    if version >= 6:
        attributes = struct.pack("=QQQ", everything, 0, 3)
    else:
        attributes = struct.pack("=Q", everything)
    rules = _check(_libc.syscall(_CREATE, attributes, ctypes.c_size_t(len(attributes)), 0), "Landlock")

    def allow(place: str, what: int) -> None:
        handle = os.open(place, os.O_PATH | os.O_CLOEXEC)
        try:
            if not os.path.isdir(place):
                what &= _FILE_ONLY
            rule = struct.pack("=Qi", what & everything, handle)
            _check(_libc.syscall(_ADD_RULE, rules, 1, rule, 0), f"Landlock for {place}")
        finally:
            os.close(handle)

    for place in [*_readable(), *more]:
        allow(place, _READ | _READ_DIR | _EXECUTE)
    for place in _devices():
        allow(place, _READ | _READ_DIR | _WRITE | (1 << 15))
    allow(str(folder), everything & ~_EXECUTE)
    _check(_libc.syscall(_RESTRICT, rules, 0), "Landlock")
    os.close(rules)


def _sockets(network: bool) -> None:
    """Refuses to make a socket: of any kind, or with *network* the local kind. Also by way of io_uring."""
    audit, socket_call = _MACHINES[platform.machine()]
    kill, refuse, allow = 0x80000000, 0x00050000 | 1, 0x7FFF0000  # 1 is EPERM
    load, equal, at_least, give = 0x20, 0x15, 0x35, 0x06
    steps = [
        (load, 0, 0, 4),  # the architecture
        (equal, 1, 0, audit),
        (give, 0, 0, kill),
        (load, 0, 0, 0),  # the call's number
        (at_least, 5, 0, 0x40000000),  # the x32 calls, which are other numbers for the same things
        (equal, 4, 0, 425),  # io_uring_setup
        (equal, 0, 2, socket_call),
        (load, 0, 0, 16),  # the kind of socket
        (equal, 1, 0, 1) if network else (at_least, 1, 1, 0),  # 1 is AF_UNIX
        (give, 0, 0, allow),
        (give, 0, 0, refuse),
    ]
    code = b"".join(struct.pack("=HBBI", *step) for step in steps)
    buffer = ctypes.create_string_buffer(code)
    program = struct.pack("@HP", len(steps), ctypes.addressof(buffer))
    _check(_libc.prctl(_SECCOMP, 2, ctypes.c_char_p(program), 0, 0), "seccomp")


def limit() -> str | None:
    """What the sandbox cannot keep out here, for the person to know before it starts."""
    if sys.platform == "darwin":
        return (
            "Note: macOS lets a locked-in program see what your other programs were started with (arguments and environment). "
            "Your files stay closed. If you keep passwords or keys in environment variables, use another account of this Mac"
        )
    return None


def _seatbelt(folder: Path, network: bool, programs: list[str]) -> None:
    import potluck

    def places(names) -> str:
        real = {os.path.realpath(name) for name in names if os.path.exists(name)}
        return " ".join(f"(subpath {json.dumps(name)})" for name in sorted(real))

    python = [sys.prefix, sys.base_prefix, sys.exec_prefix, str(Path(potluck.__file__).resolve().parent)]
    home = Path.home().resolve()
    python = [name for name in python if Path(name).resolve() not in (home, *home.parents)]
    system = [
        "/usr/bin",
        "/usr/lib",
        "/usr/libexec",
        "/usr/sbin",
        "/usr/share",
        "/bin",
        "/sbin",
        "/System",
        "/Library/Apple",
        "/Library/Frameworks",
        "/private/var/db/timezone",
        "/private/var/db/dyld",
    ]
    rules = f"""
    (version 1)
    (deny default)
    (import "bsd.sb")
    ; Apple's basic rules allow more than is needed here. What comes later wins.
    (deny network*)
    (deny file-read-data file-write* (subpath "/private/etc") (subpath "/Users") (subpath "/Volumes"))
    (allow process-fork)
    (allow signal (target same-sandbox))
    (allow sysctl-read)
    ; Not the list of programs. No rule can keep back the arguments and environment of one whose number is known or guessed:
    ; macOS gives them to every program of the same person. See `limit`.
    (deny sysctl-read (sysctl-name-prefix "kern.proc"))
    (allow file-read-metadata)
    (allow file-read* process-exec* file-map-executable {places([*system, *python, *programs])})
    (allow file-read* file-write* {places([folder])})
    (allow file-read* (literal "/") (literal "/dev/urandom") (literal "/dev/random") (literal "/private/etc/localtime"))
    (allow file-read* file-write-data (literal "/dev/null") (literal "/dev/dtracehelper"))
    (allow iokit-open)
    (allow ipc-posix-sem)
    (allow mach-lookup (global-name "com.apple.MTLCompilerService") (global-name "com.apple.system.opendirectoryd.libinfo")
      (global-name "com.apple.cvmsServ") (global-name "com.apple.gpumemd.source") (global-name "com.apple.PowerManagement.control"))
    (allow mach-lookup (xpc-service-name "com.apple.MTLCompilerService"))
    """
    if network:
        rules += """
    (allow network-outbound (remote ip))
    (allow network-inbound (local ip))
    (allow network-bind (local ip))
    (allow system-socket)
    (allow network-outbound (literal "/private/var/run/mDNSResponder"))
    (allow file-read* (literal "/private/etc/resolv.conf") (literal "/private/etc/hosts") (subpath "/private/etc/ssl"))
    (allow mach-lookup (global-name "com.apple.SystemConfiguration.configd") (global-name "com.apple.SystemConfiguration.DNSConfiguration")
      (global-name "com.apple.trustd") (global-name "com.apple.trustd.agent") (global-name "com.apple.dnssd.service"))
    """
    problem = ctypes.c_char_p()
    _libc.sandbox_init.argtypes = [ctypes.c_char_p, ctypes.c_uint64, ctypes.POINTER(ctypes.c_char_p)]
    if _libc.sandbox_init(rules.encode(), 0, ctypes.byref(problem)) != 0:
        raise NoSandbox(f"Seatbelt: {(problem.value or b'').decode(errors='replace')}")


def lock(folder: Path, network: bool = False, programs: list[str] | None = None) -> None:
    """*programs* are folders this process may also run and read things from."""
    problem = available()
    if problem:
        raise NoSandbox(problem)
    if sys.platform == "darwin":
        return _seatbelt(folder, network, programs or [])
    _check(_libc.prctl(_NO_NEW_PRIVS, 1, 0, 0, 0), "no_new_privs")
    _files(folder, [*(programs or []), *(_for_network() if network else [])])
    _sockets(network)


def die_with_parent() -> None:
    """The training ends when the worker ends, however that happens."""
    if sys.platform == "linux":
        _libc.prctl(_DEATH_SIGNAL, 9, 0, 0, 0)
    elif sys.platform == "darwin":
        after_parent(lambda: os._exit(1))


def after_parent(do) -> None:
    """Does something when the program that started this one is gone."""
    parent = os.getppid()

    def watch() -> None:
        while os.getppid() == parent:
            time.sleep(0.5)
        do()

    threading.Thread(target=watch, daemon=True).start()
