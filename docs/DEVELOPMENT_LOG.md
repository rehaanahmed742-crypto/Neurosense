# NeuroSense X — Development Log

A factual record of what was done, the commands run, and what actually happened.
No result is recorded as passing unless it was observed.

---

## 2026-11-19 — Session 1 — Environment inspection & Phase 1 start

### Commands run (environment inspection)
- `uname -a`, `cat /etc/os-release` → Arch Linux x86_64, kernel 7.2.11-arch1-1.
- `git --version` → 2.56.0. Repo exists at `/home/irfan/Projects/neurosense-x`
  on branch `master`, **no commits yet**. Git identity is configured locally.
- `python3 --version` → 3.14.8; `pip3` → 26.2.2; `venv` usable.
- `python3 -c "import importlib.util..."` → `numpy` present; `pytest` absent;
  `fastapi` absent.
- `g++ --version` → GCC 16.2.1; `clang++` → Homebrew Clang 23.1.3;
  `cmake` → 4.4.4; `make` → 4.4.1; `ninja` → **absent**.
- `node --version` → 26.12.1; `npm` → 12.2.1; `npx` → 12.2.1.
- `flutter --version`, `dart --version` → **not found**.
- `ANDROID_HOME` / `ANDROID_SDK_ROOT` → unset; `adb` → not found;
  `java -version` → not found.
- `df -h` → 70 GB filesystem, 61 GB used, **5.3 GB available (93%)**.

### Findings / constraints
- Verifiable now: Python, C++, JavaScript, Git, Node, CMake.
- Missing and required later: Flutter SDK, Dart, Android SDK, JDK, `adb`.
- Disk headroom is small; multi-GB SDK installs require explicit approval.

### Work done
- Created the full repository directory structure (103 directories).
- Added `.gitignore` covering Python/Node/C++/Flutter/secrets/user data.
- Added empty-directory placeholders (`.gitkeep`).
- Wrote `docs/architecture/PROJECT_ARCHITECTURE.md`.
- Wrote `docs/DEVELOPMENT_ROADMAP.md` and this log.

### Verification (actually executed)
- `bash scripts/check_environment.sh` → all currently-required tools present;
  Flutter/Dart/Java/adb reported as optional-missing; disk at 9.6 GB free / 86%
  (it increased since the first `df` reading).
- `python3 -m unittest discover -s tests/python -v` → **Ran 3 tests, OK**
  (layout files, layout directories, no-secrets check).
- `git commit -m "Initialize NeuroSense X foundation (Phase 1)"` → commit
  `5373dc6`, 87 files, clean working tree afterwards.

### Complete / remaining for Phase 1
- Complete: structure, docs, configs, environment check, CI skeleton, layout test, commit.
- Remaining: none blocking. Flutter SDK + Android SDK still gated on approval.

### Decisions (my calls, stated plainly)
- **Offline-first:** the backend is optional; core features must not need network.
- **MLP first:** a correct, tested MLP before any CNN/RNN/transformer work.
- **Pure-stdlib Python engine core:** no mandatory heavy dependency to run tests;
  numpy remains optional. This keeps the project runnable on a tight disk.
- **No SDK downloads yet:** due to disk constraints and the rule to ask before
  expensive changes.

---

## 2026-11-19 — Milestone A — Python reference NN engine (Phase 3)

### Decisions
- Dependency-free core (nested lists + small linalg layer) so C++/JS can mirror it.
- Shared JSON model format v1: architecture, layer dims, activations, weights,
  biases, normalization, labels, version, metrics (null until a real run).
- Fixed-weight parity fixture is explicitly labelled "NOT a trained model".
- Bugs found and fixed during testing: transposed fixture weights; `evaluate`
  compared string labels to int indices; macro-F1 expectation in the test was
  wrong (engine value 0.7333 was correct); `train()` did not record initial loss.

### Verification (actually executed)
- `python3 scripts/export_parity_fixture.py` → wrote `tests/fixtures/*.json`;
  predictions printed (e.g. 0.60300457 / 0.39699543).
- `python3 -m unittest discover -s tests/python -v` → **Ran 12 tests, OK**.
  Covers manual forward pass, softmax, shape validation, backprop loss decrease
  on XOR, all three optimizers, save/load round-trip, version rejection,
  metrics, parity fixture, and the Phase 1 layout checks.

### Files created
`engines/python/neurosense_nn/{linalg,activations,losses,layers,optimizers,model,metrics,serialization}.py`,
`scripts/export_parity_fixture.py`, `tests/python/test_nn_engine.py`,
`tests/fixtures/{model,inputs,expected}_parity.json`.

---

## 2026-11-19 — Milestone B — C++ inference engine (Phase 3)

### Decisions
- Standard-library-only JSON reader (`include/json.hpp`) instead of downloading
  a dependency: no network/large install, and the format is small.
- Static library `neurosense_nn` + `infer` CLI + standalone test binary via CTest.
- Fixed during build: mutable `operator[]` missing in the JSON wrapper; two
  C++ initializer-list deduction errors in the test fixture.

### Verification (actually executed)
- `cmake -S engines/cpp -B engines/cpp/build -DCMAKE_BUILD_TYPE=Release` → configured.
- `cmake --build engines/cpp/build -j2` → built with `-Wall -Wextra -Wpedantic`, no warnings.
- `ctest --test-dir engines/cpp/build --output-on-failure` → **2/2 tests passed**.
- `./engines/cpp/build/test_engine` → 13 checks OK, including parity values
  0.603005 / 0.396995 matching the Python fixture to 1e-9.

### Files created
`engines/cpp/include/{json.hpp,nn.hpp}`, `engines/cpp/src/nn.cpp`,
`engines/cpp/tools/infer.cpp`, `engines/cpp/CMakeLists.txt`,
`tests/cpp/test_engine.cpp`.

---

## 2026-11-19 — Milestone C — JavaScript engine and three-way parity (Phase 3)

### Decisions
- Built on Node built-ins only (`node:fs`, `node:test`); no npm packages installed.
- The same normalization + layer math is applied in all three engines.

### Verification (actually executed)
- `node --test tests/javascript/` → **3 tests, all passed**.
- C++ CLI vs JS CLI on the same fixture produced byte-identical output:
  `0.60300457 0.39699543` / `0.47648611 0.52351389` / `0.50696830 0.49303170`.

### Files created
`engines/javascript/src/index.js`, `engines/javascript/tools/infer.js`,
`tests/javascript/test_engine.test.js`.

### Status
Cross-language parity is demonstrated for forward inference. Backpropagation
and optimizer training remain Python-only by design (training is a research
task; C++/JS are inference targets). This is an intentional scope decision, not
an omission — it is documented in the architecture doc.

---
