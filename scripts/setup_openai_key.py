#!/usr/bin/env python3
"""Securely configure the replacement OPENAI_API_KEY outside the repository.

The previously shared key is considered compromised and is never searched for,
recovered, printed, or referenced. This tool only accepts a new key through
hidden terminal input and writes it to a 0600 file in the user's config dir.

Usage:
    python3 scripts/setup_openai_key.py set      # hidden prompt, stores/rotates
    python3 scripts/setup_openai_key.py check    # validates without revealing
    python3 scripts/setup_openai_key.py remove   # deletes the stored credential
"""

from __future__ import annotations

import argparse
import getpass
import os
import re
import stat
import sys
from pathlib import Path

CONFIG_DIR = Path(
    os.environ.get("NEUROSENSE_CONFIG_DIR", Path.home() / ".config" / "neurosense")
)
KEY_FILE = CONFIG_DIR / "openai.env"
KEY_PATTERN = re.compile(r"^sk-[A-Za-z0-9_-]{20,}$")


def _fail(message: str) -> int:
    print(message, file=sys.stderr)
    return 1


def set_key() -> int:
    if not sys.stdin.isatty():
        return _fail("Refusing to read a key from a non-interactive terminal.")
    key = getpass.getpass("Paste the replacement OPENAI_API_KEY (input hidden): ").strip()
    if not KEY_PATTERN.match(key):
        return _fail("Key format not recognised; nothing was stored.")
    try:
        CONFIG_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
        os.chmod(CONFIG_DIR, stat.S_IRWXU)
        # Write atomically with owner-only permissions.
        tmp = KEY_FILE.with_suffix(".tmp")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as handle:
            handle.write(f"OPENAI_API_KEY={key}\n")
        os.replace(tmp, KEY_FILE)
        os.chmod(KEY_FILE, stat.S_IRUSR | stat.S_IWUSR)
    except OSError as exc:
        return _fail(f"Could not store credential: {exc}")
    # Never echo the key, its length, or a prefix.
    print(f"Stored replacement credential at {KEY_FILE} (mode 0600).")
    return 0


def check_key() -> int:
    if not KEY_FILE.is_file():
        return _fail("No credential configured. Run: setup_openai_key.py set")
    mode = KEY_FILE.stat().st_mode & 0o777
    if mode != 0o600:
        return _fail(f"Credential file mode is {oct(mode)}, expected 0600.")
    value = ""
    for line in KEY_FILE.read_text().splitlines():
        if line.startswith("OPENAI_API_KEY="):
            value = line.split("=", 1)[1].strip()
    if not KEY_PATTERN.match(value):
        return _fail("Credential is missing or malformed; replace it.")
    print("Credential present and well-formed (value not shown).")
    return 0


def remove_key() -> int:
    if not KEY_FILE.exists():
        print("No credential stored.")
        return 0
    KEY_FILE.unlink()
    print("Stored credential removed.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("set", "check", "remove"))
    args = parser.parse_args()
    return {"set": set_key, "check": check_key, "remove": remove_key}[args.action]()


if __name__ == "__main__":
    raise SystemExit(main())
