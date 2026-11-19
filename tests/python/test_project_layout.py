"""Phase 1 foundation test: the documented repository layout exists.

This is a real, runnable check — not a placeholder. It fails if a required
part of the foundation is missing or deleted.
"""

from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

REQUIRED_PATHS = [
    "README.md",
    ".gitignore",
    ".env.example",
    "scripts/check_environment.sh",
    "docs/architecture/PROJECT_ARCHITECTURE.md",
    "docs/DEVELOPMENT_ROADMAP.md",
    "docs/DEVELOPMENT_LOG.md",
    "apps/flutter_app/pubspec.yaml",
    "engines/python/pyproject.toml",
    "engines/javascript/package.json",
    "backend/fastapi/requirements.txt",
]


class ProjectLayoutTest(unittest.TestCase):
    def test_required_files_exist(self) -> None:
        for rel in REQUIRED_PATHS:
            with self.subTest(path=rel):
                self.assertTrue((ROOT / rel).is_file(), f"missing: {rel}")

    def test_required_directories_exist(self) -> None:
        for rel in (
            "apps/flutter_app/lib/features",
            "engines/python/neurosense_nn",
            "engines/cpp/include",
            "backend/fastapi/app",
            "models/manifests",
            "tests/python",
            "tests/cpp",
            "tests/javascript",
            "docs/privacy",
        ):
            with self.subTest(path=rel):
                self.assertTrue((ROOT / rel).is_dir(), f"missing: {rel}")

    def test_no_secrets_committed_in_env_example(self) -> None:
        text = (ROOT / ".env.example").read_text(encoding="utf-8")
        self.assertIn("SECRET_KEY=replace-with-a-long-random-value", text)
        self.assertNotIn("SECRET_KEY=supersecret", text)


if __name__ == "__main__":
    unittest.main()
