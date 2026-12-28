"""Runs another program locked in: python -m potluck.locked FOLDER PROGRAMS COMMAND... It ends when whoever started it ends."""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

from . import sandbox


def main() -> None:
    folder, programs, *command = sys.argv[1:]
    sandbox.die_with_parent() if sys.platform == "linux" else None
    sandbox.lock(Path(folder), network=True, programs=[programs])
    if sys.platform == "linux":
        os.execv(command[0], command)  # noqa: S606 - the same process, so it still ends with its parent
    child = subprocess.Popen(command)  # noqa: S603
    sandbox.after_parent(child.kill)
    try:
        sys.exit(child.wait())
    finally:
        child.kill()


if __name__ == "__main__":
    main()
