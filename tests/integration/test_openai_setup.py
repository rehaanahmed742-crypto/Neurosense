"""Offline checks for private local credentials and startup precedence."""

from __future__ import annotations

import contextlib
from collections.abc import Callable
import importlib.util
import io
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location(
    "neurosense_setup_openai_key", ROOT / "scripts" / "setup_openai_key.py"
)
assert SPEC and SPEC.loader
setup = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(setup)

FAKE_KEY = "sk-" + "A" * 24
OTHER_FAKE_KEY = "sk-" + "B" * 24


class CredentialSetupTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.config = Path(self.temp.name) / "private"
        self.key_file = self.config / "openai.env"
        for name, value in (("CONFIG_DIR", self.config), ("KEY_FILE", self.key_file)):
            patcher = mock.patch.object(setup, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def run_quietly(self, func: Callable[[], int]) -> int:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return func()

    def set_fake_key(self, key: str) -> int:
        with mock.patch.object(setup.sys.stdin, "isatty", return_value=True), mock.patch.object(
            setup.getpass, "getpass", return_value=key
        ):
            return self.run_quietly(setup.set_key)

    def test_token_before_key_survives_rotation_and_removal(self) -> None:
        self.assertEqual(self.run_quietly(setup.generate_token), 0)
        token = setup._read_credentials()["NEUROSENSE_API_TOKEN"]
        self.assertEqual(self.key_file.stat().st_mode & 0o777, 0o600)
        self.assertNotIn("OPENAI_API_KEY", setup._read_credentials())
        self.assertEqual(self.run_quietly(setup.generate_token), 1)

        self.assertEqual(self.set_fake_key(FAKE_KEY), 0)
        self.assertEqual(setup._read_credentials()["NEUROSENSE_API_TOKEN"], token)
        self.assertEqual(self.set_fake_key(OTHER_FAKE_KEY), 0)
        self.assertEqual(setup._read_credentials()["NEUROSENSE_API_TOKEN"], token)
        self.assertEqual(setup._read_credentials()["OPENAI_API_KEY"], OTHER_FAKE_KEY)

        self.assertEqual(self.run_quietly(setup.remove_key), 0)
        self.assertEqual(setup._read_credentials(), {"NEUROSENSE_API_TOKEN": token})
        self.assertEqual(self.key_file.stat().st_mode & 0o777, 0o600)

    def test_removing_key_without_token_deletes_file(self) -> None:
        self.assertEqual(self.set_fake_key(FAKE_KEY), 0)
        self.assertEqual(self.run_quietly(setup.remove_key), 0)
        self.assertFalse(self.key_file.exists())

    def test_insecure_file_permissions_are_rejected(self) -> None:
        self.assertEqual(self.run_quietly(setup.generate_token), 0)
        self.key_file.chmod(0o644)
        self.assertEqual(self.run_quietly(setup.generate_token), 1)
        self.assertEqual(self.run_quietly(setup.check_key), 1)

    def test_show_token_refuses_nonterminal_output(self) -> None:
        self.assertEqual(self.run_quietly(setup.generate_token), 0)
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(setup.show_token(), 1)
        self.assertEqual(stdout.getvalue(), "")


class StartupPrecedenceTests(unittest.TestCase):
    def test_private_credentials_override_empty_project_placeholders(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "scripts").mkdir()
            (root / "backend" / "fastapi").mkdir(parents=True)
            config = root / "private"
            config.mkdir(mode=0o700)
            shutil.copy2(
                ROOT / "scripts" / "start_neurosense_backend.sh",
                root / "scripts" / "start_neurosense_backend.sh",
            )
            (root / "backend" / "fastapi" / ".env").write_text(
                "OPENAI_API_KEY=\nNEUROSENSE_API_TOKEN=\nOPENAI_ENABLED=false\n"
            )
            credential = config / "openai.env"
            credential.write_text(
                f"OPENAI_API_KEY={FAKE_KEY}\nNEUROSENSE_API_TOKEN=fake_development_token_0123456789\n"
            )
            credential.chmod(0o600)
            fake_python = root / "fake-python"
            fake_python.write_text(
                "#!/usr/bin/env python3\n"
                "import os, sys\n"
                "if sys.argv[1] != '-c':\n"
                f"    assert os.environ['OPENAI_API_KEY'] == {FAKE_KEY!r}\n"
                "    assert os.environ['NEUROSENSE_API_TOKEN'] == 'fake_development_token_0123456789'\n"
            )
            fake_python.chmod(0o700)
            env = os.environ.copy()
            env.update(
                NEUROSENSE_CONFIG_DIR=str(config), PYTHON=str(fake_python), NEUROSENSE_PORT="54831"
            )
            result = subprocess.run(
                ["bash", str(root / "scripts" / "start_neurosense_backend.sh")],
                env=env,
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn(FAKE_KEY, result.stdout)
            self.assertNotIn("fake_development_token_0123456789", result.stdout)


if __name__ == "__main__":
    unittest.main()
