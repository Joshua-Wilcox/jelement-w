#!/usr/bin/env python3
"""Check free space before a T3 agent wave or build. Never remove files."""

import argparse
import os
from pathlib import Path
import sys


GIB = 1024**3
RESERVE_GIB = 40


def check_space(paths: list[Path], growth_gib: int) -> bool:
    required = (RESERVE_GIB + growth_gib) * GIB
    checked = set()
    enough = True
    for path in paths:
        path = path.expanduser().resolve()
        while not path.exists() and path != path.parent:
            path = path.parent
        device = path.stat().st_dev
        if device in checked:
            continue
        checked.add(device)
        space = os.statvfs(path)
        free = space.f_bavail * space.f_frsize
        print(f"{path} has {free / GIB:.2f} GiB free, {required // GIB} GiB needed")
        if free < required:
            print(f"Short by {required - free:,} bytes", file=sys.stderr)
            enough = False
    return enough


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--growth-gib", required=True, type=int, help="Peak extra GiB for the whole wave")
    parser.add_argument("paths", type=Path, nargs="*", help="Additional build or cache locations")
    args = parser.parse_args()
    if args.growth_gib < 0:
        parser.error("Estimated growth cannot be negative")
    paths = [Path.cwd(), Path.home() / ".t3/worktrees", Path.home() / "Library/Developer/Xcode/DerivedData",
             Path(os.getenv("TMPDIR") or "/tmp"), *args.paths]
    try:
        if check_space(paths, args.growth_gib):
            return 0
    except OSError as error:
        print(f"Space check failed. {error}", file=sys.stderr)
    print("Pause new work. Check project storage, clean up and recheck.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
