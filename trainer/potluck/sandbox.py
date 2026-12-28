"""Locks this process in before any training starts: it can read Python and the task's folder, write only to that folder,
open no network connection, and signal nobody. Linux only (Landlock and seccomp, no root and nothing to install).

It cannot be undone, and every process and thread started afterwards is locked in as well."""

from __future__ import annotations

import ctypes
import glob
import os
import platform
import struct
import sys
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
    if sys.platform != "linux":
        return "the sandbox needs Linux"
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


def _files(folder: Path) -> None:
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

    for place in _readable():
        allow(place, _READ | _READ_DIR | _EXECUTE)
    for place in _devices():
        allow(place, _READ | _READ_DIR | _WRITE | (1 << 15))
    allow(str(folder), everything & ~_EXECUTE)
    _check(_libc.syscall(_RESTRICT, rules, 0), "Landlock")
    os.close(rules)


def _no_network() -> None:
    """Refuses to make a socket of any kind, also by way of io_uring."""
    audit, socket_call = _MACHINES[platform.machine()]
    kill, refuse, allow = 0x80000000, 0x00050000 | 1, 0x7FFF0000  # 1 is EPERM
    load, equal, at_least, give = 0x20, 0x15, 0x35, 0x06
    steps = [
        (load, 0, 0, 4),  # the architecture
        (equal, 1, 0, audit),
        (give, 0, 0, kill),
        (load, 0, 0, 0),  # the call's number
        (at_least, 3, 0, 0x40000000),  # the x32 calls, which are other numbers for the same things
        (equal, 2, 0, socket_call),
        (equal, 1, 0, 425),  # io_uring_setup
        (give, 0, 0, allow),
        (give, 0, 0, refuse),
    ]
    code = b"".join(struct.pack("=HBBI", *step) for step in steps)
    buffer = ctypes.create_string_buffer(code)
    program = struct.pack("@HP", len(steps), ctypes.addressof(buffer))
    _check(_libc.prctl(_SECCOMP, 2, ctypes.c_char_p(program), 0, 0), "seccomp")


def lock(folder: Path) -> None:
    problem = available()
    if problem:
        raise NoSandbox(problem)
    _check(_libc.prctl(_NO_NEW_PRIVS, 1, 0, 0, 0), "no_new_privs")
    _files(folder)
    _no_network()


def die_with_parent() -> None:
    """The training ends when the worker ends, however that happens."""
    if sys.platform == "linux":
        _libc.prctl(_DEATH_SIGNAL, 9, 0, 0, 0)
