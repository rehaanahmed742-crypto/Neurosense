# Toolchain setup

## Current state (verified 2026-11-19)

| Tool | Version | Status |
|------|---------|--------|
| Git | 2.56.0 | ✅ installed |
| Python | 3.14.8 (+ pip 26.2.2, numpy) | ✅ installed |
| GCC / Clang | 16.2.1 / 23.1.3 | ✅ installed |
| CMake | 4.4.4 | ✅ installed |
| GNU Make | 4.4.1 | ✅ installed |
| Node.js / npm | 26.12.1 / 12.2.1 | ✅ installed |
| Ninja | — | ❌ missing (Make is available, so not blocking) |
| pytest / FastAPI | — | ❌ missing (installed into venv in later phases) |
| Flutter / Dart | — | ❌ missing |
| Android SDK / JDK / adb | — | ❌ missing |

Disk: 70 GB total, **5.3 GB free**. This is the reason SDK installs are gated.

## Check what is installed at any time

```bash
bash scripts/check_environment.sh
```

## Python

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r backend/fastapi/requirements.txt   # later phases
```

The reference NN engine uses only the Python standard library at runtime, so
tests can run without any installation.

## C++

```bash
cmake -S engines/cpp -B engines/cpp/build -DCMAKE_BUILD_TYPE=Release
cmake --build engines/cpp/build
ctest --test-dir engines/cpp/build --output-on-failure
```

## JavaScript

```bash
node --test tests/javascript/
```

## Flutter (requires approval — large download)

Flutter is needed to compile the app, run `flutter test`, and build APK/AAB.
On Arch Linux the usual route is the official tarball or `pacman -S flutter`
(and `pacman -S jdk17-openjdk android-sdk ...` for Android builds). Budget
~1–2 GB for Flutter and ~2–3 GB for Android SDK + JDK. Free space is currently
5.3 GB, so this must be done deliberately, possibly after freeing space.

Do not run SDK installation commands until the disk constraint is resolved and
approval is given.
