#!/usr/bin/env python3
"""Configure an OpenAI key and development token outside the repository.

This tool accepts a key through hidden terminal input and writes it to a 0600
file in the user's config directory. Revoke any exposed key and replace it.

Usage:
    python3 scripts/setup_openai_key.py set             # hidden key prompt
    python3 scripts/setup_openai_key.py generate-token  # create a development token
    python3 scripts/setup_openai_key.py show-token      # display token in a terminal
    python3 scripts/setup_openai_key.py check           # validate without revealing
    python3 scripts/setup_openai_key.py remove          # remove the OpenAI key
"""

from __future__ import annotations

import argparse
import getpass
import os
import re
import secrets
import stat
import sys
import tempfile
from pathlib import Path

CONFIG_DIR = Path(
    os.environ.get("NEUROSENSE_CONFIG_DIR", Path.home() / ".config" / "neurosense")
)
KEY_FILE = CONFIG_DIR / "openai.env"
KEY_PATTERN = re.compile(r"^sk-[A-Za-z0-9_-]{20,}$")
TOKEN_PATTERN = re.compile(r"^[A-Za-z0-9_-]{20,}$")


def _fail(message: str) -> int:
    print(message, file=sys.stderr)
    return 1


def _read_credentials() -> dict[str, str]:
    if not KEY_FILE.exists():
        return {}
    mode = KEY_FILE.stat().st_mode & 0o777
    if mode != 0o600:
        raise ValueError(f"Credential file mode is {oct(mode)}, expected 0600.")
    values: dict[str, str] = {}
    for line in KEY_FILE.read_text().splitlines():
        name, separator, value = line.partition("=")
        if separator and name in {"OPENAI_API_KEY", "NEUROSENSE_API_TOKEN"}:
            values[name] = value.strip()
    token = values.get("NEUROSENSE_API_TOKEN", "")
    if token and not TOKEN_PATTERN.fullmatch(token):
        raise ValueError("Stored development token is malformed.")
    return values


def _write_credentials(values: dict[str, str]) -> None:
    CONFIG_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(CONFIG_DIR, stat.S_IRWXU)
    fd, name = tempfile.mkstemp(prefix=".openai-", dir=CONFIG_DIR)
    try:
        with os.fdopen(fd, "w") as handle:
            for key in ("OPENAI_API_KEY", "NEUROSENSE_API_TOKEN"):
                if values.get(key):
                    handle.write(f"{key}={values[key]}\n")
        os.replace(name, KEY_FILE)
        os.chmod(KEY_FILE, stat.S_IRUSR | stat.S_IWUSR)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def set_key() -> int:
    if not sys.stdin.isatty():
        return _fail("Refusing to read a key from a non-interactive terminal.")
    key = getpass.getpass("Paste the replacement OPENAI_API_KEY (input hidden): ").strip()
    if not KEY_PATTERN.fullmatch(key):
        return _fail("Key format not recognised; nothing was stored.")
    try:
        values = _read_credentials()
        values["OPENAI_API_KEY"] = key
        _write_credentials(values)
    except (OSError, ValueError) as exc:
        return _fail(f"Could not store credential: {exc}")
    print(f"Stored replacement credential at {KEY_FILE} (mode 0600).")
    return 0


def generate_token() -> int:
    try:
        values = _read_credentials()
        if values.get("NEUROSENSE_API_TOKEN"):
            return _fail("A development token already exists; it was not changed.")
        key = values.get("OPENAI_API_KEY", "")
        if key and not KEY_PATTERN.fullmatch(key):
            return _fail("Stored OpenAI key is malformed; replace it first.")
        values["NEUROSENSE_API_TOKEN"] = secrets.token_urlsafe(32)
        _write_credentials(values)
    except (OSError, ValueError) as exc:
        return _fail(f"Could not store development token: {exc}")
    print(f"Stored development token at {KEY_FILE} (mode 0600; value hidden).")
    return 0


def show_token() -> int:
    if not sys.stdout.isatty():
        return _fail("Refusing to display a development token outside a terminal.")
    try:
        token = _read_credentials().get("NEUROSENSE_API_TOKEN", "")
    except (OSError, ValueError) as exc:
        return _fail(f"Could not read development token: {exc}")
    if not token:
        return _fail("No development token configured. Run: setup_openai_key.py generate-token")
    print(token)
    return 0


def check_key() -> int:
    try:
        values = _read_credentials()
    except (OSError, ValueError) as exc:
        return _fail(f"Could not read credentials: {exc}")
    if not KEY_PATTERN.fullmatch(values.get("OPENAI_API_KEY", "")):
        return _fail("Credential is missing or malformed; replace it.")
    print("Credential present and well-formed (value not shown).")
    print("Development token: " + ("present" if values.get("NEUROSENSE_API_TOKEN") else "not configured"))
    return 0


def remove_key() -> int:
    if not KEY_FILE.exists():
        print("No credential stored.")
        return 0
    try:
        values = _read_credentials()
        values.pop("OPENAI_API_KEY", None)
        if values.get("NEUROSENSE_API_TOKEN"):
            _write_credentials(values)
        else:
            KEY_FILE.unlink()
    except (OSError, ValueError) as exc:
        return _fail(f"Could not remove credential: {exc}")
    print("Stored OpenAI credential removed; any development token was retained.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("set", "generate-token", "show-token", "check", "remove"))
    args = parser.parse_args()
    return {
        "set": set_key,
        "generate-token": generate_token,
        "show-token": show_token,
        "check": check_key,
        "remove": remove_key,
    }[args.action]()


if __name__ == "__main__":
    raise SystemExit(main())
