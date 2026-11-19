# NeuroSense X — Project Architecture

**Version:** 0.1.0
**Date:** 2026-11-19
**Status:** Foundation approved for implementation

---

## 1. What this document is for

This is the map of the whole system. It explains the parts, why each part
exists, and how data moves between them. It is written in plain language.

The most important idea: **NeuroSense X is a tool that gives information, not a
medical device and not a replacement for established mobility aids.** Every
module must communicate uncertainty. We never invent observations, never
silently rewrite a user's message, and never claim untrained models work.

---

## 2. System at a glance

```
                       ┌─────────────────────────────────────────┐
                       │              Flutter App                │
                       │  (one codebase → Android/Linux/Win/mac) │
                       │  Material 3 · Riverpod · GoRouter       │
                       └───────┬─────────────────────┬───────────┘
                               │ local (offline)     │ network (optional)
                               ▼                     ▼
              ┌────────────────────────────┐   ┌──────────────────────────┐
              │  On-device inference layer │   │  FastAPI backend (opt-in)│
              │  C++ engine via FFI        │   │  REST + WebSocket/stream │
              │  (MediaPipe / TFLite later)│   │  PostgreSQL (server side)│
              └────────────┬───────────────┘   └────────────┬─────────────┘
                           │                                │
                           ▼                                ▼
              ┌────────────────────────────┐   ┌──────────────────────────┐
              │   SQLite (local-first)     │   │  PostgreSQL              │
              │   prefs · history · memory │   │  accounts · experiments  │
              └────────────────────────────┘   └──────────────────────────┘

   Offline research toolchain (no app required):
   Python training ──▶ exported model (.json manifest + weights)
        │                       │
        │                       ├──▶ C++ inference (native speed + parity tests)
        │                       └──▶ JS inference (browser / interoperability)
        └──▶ evaluation reports (accuracy, macro-F1, confusion matrix)
```

### Why this shape?

- **Offline first.** The accessibility features people rely on must work
  without internet. The backend is an *optional* extension, not a dependency.
- **One app, many platforms.** Flutter shares UI and business logic; only
  camera, microphone, vibration and inference bindings are platform-specific.
- **Shared model format.** One exported model file is read by Python, C++ and
  JavaScript. This makes results reproducible and testable across languages.

---

## 3. Repository layout

| Path | Purpose |
|------|---------|
| `apps/flutter_app/` | Flutter/Dart application (all platforms) |
| `engines/python/` | `neurosense_nn` — reference MLP, training, export, evaluation |
| `engines/cpp/` | Native inference engine (headers + sources + CLI) |
| `engines/javascript/` | Browser/Node inference engine (ES modules) |
| `backend/fastapi/` | Optional REST/streaming API, SQLAlchemy models, Pydantic schemas |
| `models/manifests/` | Model architecture + metadata (versioned) |
| `models/weights/` | Weight binaries (git-ignored; produced by training) |
| `models/labels/` | Output label maps |
| `datasets/documentation/` | Dataset sources, licences, limitations — **no fabricated data** |
| `research/experiments/` | Reproducible experiment configs and artifacts |
| `research/evaluation/` | Metrics and confusion matrices (real results only) |
| `research/reports/` | Human-readable research notes |
| `tests/` | Cross-language and integration tests |
| `scripts/` | Environment checks, build helpers, data prep entry points |
| `docs/` | Architecture, setup, deployment, privacy documentation |

---

## 4. Layer responsibilities

### 4.1 Flutter app (presentation + state)

- **Routing:** GoRouter with one route per module. Every navigation item
  resolves to a real screen.
- **State:** Riverpod providers. Providers own *state and use cases*, never raw
  platform APIs directly — that keeps widgets testable.
- **Design system:** `lib/core/theme/` holds the dark-first premium palette,
  typography scale, spacing and accessible control sizes. Light theme shares
  the same tokens.
- **Feature folders:** each module is self-contained (`data`, `domain`,
  `presentation`). Modules depend on shared core, never on each other.
- **Platform channel boundary:** `lib/core/permissions/` and feature `data`
  layers talk to camera/mic/vibration via narrow interfaces. A fake
  implementation is used in tests — no real hardware required to run tests.

### 4.2 Neural-network engine (three languages, one format)

The engine is an educational, correct, testable **MLP** first. It is the shared
inference substrate for static gesture classification and other tabular
classifiers.

Files (one per language) implement: Tensor (nested arrays), matrix ops, Dense
layer, weights + biases, forward pass, activation functions (ReLU, sigmoid,
softmax, tanh), loss (cross-entropy, MSE), backpropagation, gradient descent + a
simple optimizer, serialization, load, predict, evaluate.

**Shared model format** (single JSON document, versioned):

```json
{
  "format_version": 1,
  "model_version": "mlp-gesture-0001",
  "architecture": "MLP",
  "input": { "name": "landmarks", "size": 42, "normalization": {"mean": 0.0, "std": 1.0} },
  "layers": [
    { "type": "dense", "units": 32, "activation": "relu",
      "weights": [[...]], "biases": [...] }
  ],
  "output": { "activation": "softmax", "labels": ["hello", "thank_you"] },
  "metrics": { "source": "research/experiments/...", "accuracy": null }
}
```

Rules:
- `metrics` are `null` until a real training run writes them. No fabricated numbers.
- Parity tests load the *same* JSON in all three engines and assert predictions
  agree within a small numeric tolerance (e.g. `1e-6`). Verified 2026-11-19:
  Python, C++ and JS outputs match to at least 1e-9 on the shared fixture.
- Training (backpropagation, optimizers) is implemented in **Python only** by
  design. C++ and JavaScript are inference targets. This keeps the research
  loop in one auditable place; do not add training to the other engines without
  a concrete need and equivalent tests.

#### Training pipeline (`engines/python/neurosense_train/`)

`config → dataset validation → signer-grouped split → train-fitted normalization
→ training loop → held-out evaluation → export → cross-language check`.

Why this order: normalization statistics are fitted **only on the training
split**, and all samples from one signer stay in one split. Both prevent
leakage; without them a reported accuracy would be misleading. The test split
is evaluated once at the end. Reports and manifests record the dataset source,
full config, seed, signer groups and loss history. If no dataset file exists,
`run_experiment` returns status `no_dataset` and writes nothing — it does not
invent results.


### 4.3 FastAPI backend (optional)

- Layered like the app: `api/v1` routes → `services` (business logic) →
  `db` (SQLAlchemy) with `schemas` (Pydantic) at the boundary.
- Validation, structured error envelopes, structured JSON logging, OpenAPI docs.
- Secrets only from environment variables (`.env.example` is committed; `.env`
  is not).
- Local SQLite or no backend at all for offline use; PostgreSQL for server
  deployments via `DATABASE_URL`.

---

## 5. Module→technology mapping

| Module | Inputs | Core tech | Offline? | Honest limitation |
|--------|--------|-----------|----------|-------------------|
| GestureMind | camera, text, mic | MediaPipe hands → MLP classifier, TTS/STT | supported models | isolated gestures ≠ continuous ISL translation |
| MindPicture | camera, voice | object detection, OCR, scene description | supported models | describes only observed objects; no invented depth |
| SharedContext | voice + gestures | STT → text → gesture → TTS + history | yes | never rewrites the intended message |
| SafePath | camera | obstacle detection, audio/haptic alerts | yes | supplementary only; never "guaranteed safe" |
| VisualMemory | approved observations | local SQLite + search + voice query | yes | remembered location may be outdated |
| BioSense | microphone | experimental sound/behavior classifier | yes | classification, not "animal language" |
| Research Lab | datasets | Python training + evaluation reports | yes | no fabricated data or scores |

---

## 6. Data and privacy model

- **Local-first:** preferences, gesture history, visual memory and observation
  history live in on-device SQLite.
- **Explicit consent:** camera/mic are never activated silently; recording is
  never stored without an explicit user action and a clear indicator.
- **User control:** every stored category has delete/clear controls.
- **Secrets:** environment variables only; no keys in source.
- **Transport:** HTTPS for any cloud feature; certificate validation on.

---

## 7. Testing strategy

| Layer | Tool | What it proves |
|-------|------|----------------|
| Python engine | `pytest` (pure-python fallback runner included) | forward/backward, save/load |
| C++ engine | CTest + standalone asserts | same math natively |
| JS engine | `node --test` | same math in JS |
| Parity | shared JSON fixture | all three predict identically |
| Backend | FastAPI TestClient | validation, errors, routes |
| Flutter | `flutter test` (needs SDK) | navigation, widgets, a11y basics |

Real metrics (accuracy, macro-F1, latency) are produced only from real
experiments and written to `research/evaluation/` — never hardcoded into UI.

---

## 8. Known environment constraints (2026-11-19)

Inspection found **no Flutter/Dart SDK, no Android SDK, no JDK** and only
**5.3 GB free disk**. Therefore:

- Python, C++ and JS engines, the backend, and all automated tests for them
  are fully buildable and verifiable now.
- Flutter source can be written and reviewed now, but **compiling it, running
  `flutter test`, and producing APK/AAB require installing the Flutter SDK
  (~1–2 GB) plus Android SDK + JDK (~2–3 GB)**. This needs your approval first
  (see `docs/setup/TOOLCHAIN.md`).

No build or test result will be reported as passed unless it was actually run.
