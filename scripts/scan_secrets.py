#!/usr/bin/env python3
"""Fail if a credential-shaped value is present in tracked source files.

Run before commits: python3 scripts/scan_secrets.py
The previous compromised key is not searched for; only the generic shape is.
"""

from __future__ import annotations

import re
import subprocess
import sys

PATTERN = re.compile(r"sk-[A-Za-z0-9_-]{20,}")
ALLOW = {".env.example"}


def main() -> int:
    files = subprocess.run(
        ["git", "ls-files"], capture_output=True, text=True, check=True
    ).stdout.splitlines()
    offenders: list[str] = []
    for name in files:
        if name.split("/")[-1] in ALLOW:
            continue
        try:
            with open(name, "r", encoding="utf-8", errors="ignore") as handle:
                for number, line in enumerate(handle, 1):
                    if PATTERN.search(line):
                        offenders.append(f"{name}:{number}")
        except (OSError, UnicodeError):
            continue
    if offenders:
        print("Credential-shaped values found in tracked files:", file=sys.stderr)
        for item in offenders:
            print(f"  {item}", file=sys.stderr)
        return 1
    print("Secret scan clean.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
