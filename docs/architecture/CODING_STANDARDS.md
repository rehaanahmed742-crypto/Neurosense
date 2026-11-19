# Coding standards

These rules keep the codebase consistent and readable. Keep changes small.

## General
- Meaningful names. No single-letter variables except loop indices `i`, `j`.
- One responsibility per file/class/function.
- Comments explain *why*, not *what*. Do not restate the code.
- No secrets, API keys, tokens or real user data in source or tests.
- Never report a test as passing unless it was actually executed.

## Python
- PEP 8, 4-space indent, 88-char line target.
- Type hints on public functions.
- Standard library first; justify every third-party dependency.
- Tests in `tests/python/`, runnable with `python3 -m unittest discover`.

## C++
- C++17, 2-space indent, header guards via `#pragma once`.
- No raw `new`/`delete` in application code; use value semantics / std types.
- Keep the inference core free of platform I/O; CLI tool handles I/O.
- Build warnings on (`-Wall -Wextra -Wpedantic`); fix them.

## JavaScript
- ES modules, 2-space indent, semicolons.
- No dependency required for the engine; use built-in `node:test`.
- Keep browser and Node compatibility (no Node-only APIs in engine core).

## Dart / Flutter
- Follow `flutter analyze` clean. 2-space indent.
- Widgets stay dumb; Riverpod providers own logic.
- Every user-facing string is accessible (semantic labels where needed).
- No decorative buttons — every control must do something.

## Git
- Small, focussed commits with imperative messages: `Add MLP forward pass`.
- Never commit generated weights, recordings, databases, or `.env` files.
