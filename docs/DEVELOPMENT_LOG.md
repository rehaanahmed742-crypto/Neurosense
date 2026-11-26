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

## 2026-11-19 — Milestone D — FastAPI backend + SQLite (Phases 4/14)

### Decisions
- Layered layout: `api/v1` routes → `services` → SQLAlchemy `db` ← Pydantic `schemas`.
- Local SQLite by default; PostgreSQL via `DATABASE_URL` in Docker Compose.
- `X-User-Id` is explicitly documented as a **development scoping placeholder,
  not authentication** — production must replace it.
- POST `/v1/gestures/recognize` returns **501** with an explicit "will not invent
  predictions" message until a real model is wired in.
- Preferences, visual memory and conversation history are user-scoped and
  deletable; no raw camera/audio data is stored.

### Verification (actually executed)
- `python3 -m venv .venv` + `pip install -r backend/fastapi/requirements.txt` →
  backend dependencies installed (no large/persistent project files added).
- `.venv/bin/python -m unittest discover -s tests/integration -v` →
  **Ran 8 tests, OK**: health, preferences CRUD, structured 422, missing header,
  no-fake-prediction 501, memory CRUD + cross-user isolation, conversation flow,
  empty experiments list. Fixed a SQLite ResourceWarning by disposing the engine.

### Files created
`backend/fastapi/app/{main,schemas,services}.py`, `app/core/{config,logging,errors}.py`,
`app/db/{base,models}.py`, `app/api/v1/router.py`, `backend/fastapi/Dockerfile`,
`docker-compose.yml`, `tests/integration/test_backend.py`.

---

## 2026-11-19 — Milestone E — Flutter frontend source (Phase 2, not compiled)

### Decisions
- User's Riverpod choice kept; the Flutter architecture skill's layering was
  applied in spirit: lean views, state in providers, data via repositories/services.
- Nine GoRouter routes, responsive shell (rail on desktop, drawer + bottom bar
  on mobile), dark-first premium design system with light/high-contrast modes.
- No module screen shows a fake prediction. Screens explain what real data/model
  each feature needs and route to Research Lab or Settings.
- Settings controls are functional and persist locally via SharedPreferences.

### Verification
- **Not compiled or tested:** Flutter/Dart SDK is not installed (approved
  constraint). `apps/flutter_app/test/widget/navigation_test.dart` was written
  but NOT run. No claim of a passing Flutter build or test is made.

### Files created
`lib/main.dart`, `lib/app/{app,providers}.dart`,
`lib/core/{constants,theme,routing,error,permissions}/…`,
`lib/shared/widgets/{app_shell,module_page}.dart`,
nine feature screen files, `test/widget/navigation_test.dart`,
`docs/privacy/PRIVACY.md`.

---

## 2026-11-19 — Full verification run

Executed from the repository root:
- `python3 -m unittest discover -s tests/python` → **12 tests, OK**.
- `ctest --test-dir engines/cpp/build --output-on-failure` → **2/2 passed**.
- `node --test tests/javascript/` → **3 passed, 0 failed**.
- `.venv/bin/python -m unittest discover -s tests/integration` → **8 tests, OK**.

Also updated: roadmap statuses, architecture note that training is Python-only,
and `docs/setup/COMMANDS.md` with every exact command.

---

## 2026-11-19 — Milestone F — Reproducible training pipeline (Phase 4)

### Skills read before implementation
`ai-ml-development` (+ best-practices reference), `scikit-learn-best-practices`,
`test-driven-development` (+ writing-good-tests reference), and the
`flutter-apply-architecture-best-practices` skill from the previous milestone.
Key applied rules: split before preprocessing, group-aware splitting, fit
scalers on train only, set seeds, write the test first and watch it fail.

### TDD cycles (RED then GREEN, both observed)
- Cycle 1 `tests/python/test_training_foundation.py`: RED = `ModuleNotFoundError:
  neurosense_train`; GREEN = 9 tests OK after implementing config, dataset
  validation and signer-grouped splitting.
- Cycle 2 `tests/python/test_training_pipeline.py`: RED = `ModuleNotFoundError:
  neurosense_train.pipeline`; one GREEN failure exposed a missing `json` import
  in `pipeline.py`, fixed; GREEN = 6 tests OK.

### Verification (actually executed)
- Full suite: Python **27 tests OK**; C++ **2/2**; JavaScript **3 pass, 0 fail**;
  backend **8 tests OK**.
- CLI smoke test on SYNTHETIC TEST DATA ONLY:
  `PYTHONPATH=engines/python python3 -m neurosense_train.cli validate ...` →
  `VALID: 30 samples, 5 signers`; `... run ...` → status `ok`, trained on 18
  samples from 3 signers with 1.0 accuracy **on separable synthetic data —
  this is a pipeline smoke test, NOT a research result**.
- `python3 scripts/verify_exported_model.py <exported-model>` →
  `parity OK: Python, C++ and JS agree (max |diff| = 2.378e-18)`.
- Missing-dataset path returns `no_dataset` and writes no artifacts (tested).

### Files created
`engines/python/neurosense_train/{__init__,config,dataset,splitting,preprocessing,trainer,evaluation,export,pipeline,cli}.py`,
`tests/python/test_training_foundation.py`, `tests/python/test_training_pipeline.py`,
`scripts/verify_exported_model.py`, `datasets/documentation/DATASET_FORMAT.md`,
`research/experiments/template_config.json`, `research/README.md`.
Updated: architecture doc, roadmap, COMMANDS.md.

### Limitations
No real dataset was downloaded or trained on. Reports flag synthetic data with
`data_is_synthetic: true`. No accuracy may be quoted as a research finding.

---

## 2026-11-19 — Dataset research and compatibility analysis (approval checkpoint)

### Audit performed
- `git status` clean; latest commit `7b5ce53`; 168 tracked files; 7.3 GB free.
- Re-read architecture, roadmap, dataset format doc, training pipeline modules,
  shared model format and existing tests. Checked skill directories: installed
  AI/ML, CV, Python, backend and C++ skills confirmed. Of the Flutter skills
  named in the continuation prompt, only `flutter-apply-architecture-best-practices`
  actually exists; the others (`flutter-build-responsive-layout`,
  `flutter-setup-declarative-routing`, `flutter-add-widget-test`,
  `dart-add-unit-test`, `dart-setup-ffi-assets`, `dart-use-ffigen`) are NOT installed.

### Research method
Web search returned HTTP 402, so official project pages were fetched directly.
Verified HaGRIDv2 facts from its official README and `download.py`; checked
archive size with an HTTP HEAD request (no dataset bytes downloaded). Checked
WLASL README/homepage and MS-ASL official page. Attempted DNS/HEAD checks on
the HaGRID v1 host (no response; host no longer resolves).

### Verified findings
- HaGRIDv2: 33 gesture classes + no_gesture, 65,977 signers, 1,086,158 images,
  1,308,352 hands with MediaPipe landmarks, official split by `user_id`,
  variant of CC BY-SA 4.0. Annotation archive = 719,041,314 bytes (~686 MiB);
  images are NOT needed for a landmark-only baseline.
- HaGRID v1 host DNS no longer resolves → unusable.
- WLASL: C-UDA licence, explicitly no commercial use, video-based → rejected.
- MS-ASL: video-based, licence not stated on the official page → deferred.
- Sign Language MNIST / ASL Alphabet: no signer IDs → cannot satisfy
  signer-independent evaluation → rejected.

### Verification executed
- Planned config parses as valid JSON.
- `PYTHONPATH=engines/python python3 -m neurosense_train.cli run --config research/experiments/hagrid_v2_landmarks_baseline.json --root .`
  → `[no_dataset] dataset file not found: datasets/processed/hagridv2_singlehand.jsonl`,
  exit 1. No dataset was downloaded and no artifacts were written.

### Files created
`datasets/documentation/CANDIDATE_DATASETS.md`,
`research/experiments/HAGRID_BASELINE_PLAN.md`,
`research/experiments/hagrid_v2_landmarks_baseline.json`.

### Status
STOPPED FOR APPROVAL. No downloads, no installs, no training, no code changes to
the model format or engines.

---

## 2026-11-19 — Real HaGRIDv2 baseline (approved milestone)

### Approval conditions handled
1. Only the official annotations archive downloaded; no images. ✅
2. Official source verified; size, member count, exact uncompressed size and
   ZIP CRC integrity checked **before** any conversion/extraction. ✅
3. Disk checked before download (7.3 GB free) and after (6.7 GB). The 3.96 GiB
   archive was **not extracted**; JSON is streamed from the ZIP. ✅
4. No ML frameworks or new dependencies installed. ✅
5. CC BY-SA 4.0 obligations documented in `datasets/documentation/HAGRIDV2_LICENSING.md`;
   no commercial-use clearance claimed. ✅
6. Loader implemented and converted valid samples to the documented JSONL. ✅
7. Invalid/empty/unsupported samples filtered and counted in
   `datasets/documentation/hagrid_preparation_stats.json`. ✅
8. Signer-independent split verified: zero signer overlap between splits. ✅
9. Trained with the existing pipeline. ✅
10. Real train/val/test metrics, per-class metrics and confusion matrix recorded. ✅
11. Exported to the existing shared JSON format (v1). ✅
12. Python/C++/JS parity verified on the real exported model. ✅
13. No fabricated results; no architectural changes. ✅
14. Tests run, docs updated, committed. ✅

### TDD
`tests/python/test_hagrid_loader.py` written first; RED =
`ModuleNotFoundError: neurosense_train.hagrid`; two GREEN-stage failures fixed
(empty-landmark ordering, a `.get(..., 0)` test expectation); GREEN = 5 tests OK.

### Verification (actually executed)
- Download: 719,041,314 bytes, exact match to HTTP `Content-Length`.
- ZIP: 121 members; 4,248,754,505 bytes (3.96 GiB) uncompressed; CRC test passed.
- Preparation: 231,160 entries seen; 6,600 written; 3,525 signers; 11 balanced
  classes; exclusions documented (class cap 193,584; signer cap 27,893; empty
  2,613; ambiguous 469; no matching hand 1).
- Validation: `VALID: 6600 samples, 3525 signers`.
- Training: 4,533 train / 1,116 val / 951 test samples; 2,468/529/528 signers;
  **0 overlap**. Train loss 2.640904 → 0.187201, val loss 2.609156 → 0.235580.
- **Test accuracy 0.939012, macro-F1 0.939902**; validation accuracy 0.941756,
  macro-F1 0.942083. Per-class metrics and confusion matrix in
  `research/evaluation/HAGRID_BASELINE_REPORT.md` and the JSON report.
- Parity on the real exported model: **max |diff| = 2.029e-09**.
- Full suite: Python **32 tests OK**; C++ **2/2**; JS **3 pass**; backend **8 OK**.

### Files created
`engines/python/neurosense_train/hagrid.py`, `scripts/prepare_hagrid.py`,
`tests/python/test_hagrid_loader.py`,
`datasets/documentation/{CANDIDATE_DATASETS.md,HAGRIDV2_LICENSING.md,hagrid_preparation_stats.json}`,
`research/evaluation/{hagridv2-singlehand-mlp-v1.json,HAGRID_BASELINE_REPORT.md}`,
`models/manifests/hagridv2-singlehand-mlp-v1.json`.

### Files modified
`research/experiments/hagrid_v2_landmarks_baseline.json` (hyperparameters sized
for CPU), `engines/python/neurosense_train/__init__.py`, roadmap, this log.

### Limitations
Generic gestures, not ISL; static and isolated, not continuous signing; no
on-device latency/battery data; licence obligations need legal review; the
processed JSONL and raw ZIP are git-ignored, but the manifest and report are
committed as reproducible artifacts.

---

## 2026-11-26 — BioSense ESC-50 baseline + GestureMind camera fixes

### TDD
`tests/python/test_bio_features.py` written first; RED =
`ModuleNotFoundError: neurosense_bio`; one GREEN failure from a collapsed mel
filterbank at 8 kHz was fixed by clamping to adjacent bins; a test bug reading
a file after its temp directory closed was corrected; GREEN = 4 tests OK.

### Verification actually executed
- ESC-50 ZIP: 616 MB, SHA-256 `805afc…7a79ce` recorded (no official checksum
  published), ZIP CRC passed, 2,000 WAVs, `esc50.csv` 2,000 rows.
- `prepare_biosense.py`: 400/400 animal clips converted to 26 MFCC statistics;
  output 214 KB; `src_file` used as `signer_id`.
- `validate`: 400 samples / 267 signers. `run`: 245/72/83 signer-disjoint
  split (160/53/54 signers, zero overlap), **test accuracy 0.421687,
  macro-F1 0.428917**; cat F1=0.0, rooster F1=0.923.
- Parity on the real exported model: **max |diff| = 4.965e-09**.
- Camera fixes: `flutter analyze` → 0 errors/0 warnings; `flutter test` →
  28 tests OK; `flutter build apk --debug` → exit 0; APK 252 MB served over
  WiFi at `http://192.168.1.2:8000/app-debug.apk` (HTTP 200 verified).
- Disk: 409 MB → cleaned approved Gradle caches → 5.1 GB → dataset+APK →
  4.5 GB (later 409 MB after rebuild); never deleted protected files.

### Files created
`engines/python/neurosense_bio/{__init__,features}.py`,
`tests/python/test_bio_features.py`, `scripts/prepare_biosense.py`,
`research/experiments/biosense_esc50_baseline.json`,
`research/evaluation/{biosense-esc50-mlp-v1.json,BIOSENSE_BASELINE_REPORT.md}`,
`models/manifests/biosense-esc50-mlp-v1.json`,
`datasets/documentation/BIOSENSE_DATASET_PLAN.md`,
`docs/setup/MEDIAPIPE_MODEL.md`, GestureMind Dart camera files.

### Limitations
BioSense baseline is weak (0.42 accuracy) and experimental only; ESC-50 is
CC BY-NC 3.0 (non-commercial); camera fixes compiled and passed widget tests
but were not verified on a device.

---

## 2026-11-26 — Fulfilling remaining limitations (audio pipeline, release APK)

### TDD
`test/unit/audio_features_test.dart` written against a synthetic WAV fixture
exported by `scripts/export_audio_fixture.py`; Dart MFCC matches Python to
1e-5. `test/unit/biosense_controller_test.dart` written with a fake
`AudioCapture` and injected permission/path functions; two GREEN-stage
failures fixed (path_provider unavailable in tests → injected temp path;
long status text overflow → `Expanded`). GREEN = 33 Flutter tests total.

### Changes
- Python MFCC switched to a power-of-two FFT so Dart and Python match;
  dataset regenerated and model retrained: **test accuracy 0.433735,
  macro-F1 0.430034**; parity max diff 4.920e-09. Report numbers updated.
- Added `record ^7.2.0`, `RECORD_AUDIO` permission, and the BioSense model
  manifest as an app asset.
- Added `AudioCapture` interface + `RecordAudioCapture`, `BioSenseController`
  (permission, recording, feature extraction, on-device classification,
  immediate deletion of the recording), and a functional BioSense screen.
- Release APK built: `app-release.apk`, 113.0 MB, valid APK (unzip -t clean).
- `flutter analyze`: 0 errors/0 warnings; `flutter test`: 33 passed.

### Honest limitation
`flutter_tts` 4.2.5 is already the latest published version and still applies
the Kotlin Gradle Plugin, so Flutter's warning is upstream. Fixing it would
require replacing the plugin; it is documented rather than hidden.

### Disk
Final free space 42 MB (below the 2 GB floor) — no further builds attempted.

---
