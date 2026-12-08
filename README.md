# NeuroSense X

An open, privacy-conscious, research-oriented accessibility platform built as
one shared Flutter application plus a small, transparent neural-network engine.

> **Important:** NeuroSense X is an assistive information tool. It does **not**
> restore eyesight, read thoughts, translate animal language, or guarantee
> physical safety. It does not replace a white cane, guide dog or other
> established mobility aid. Outputs may be uncertain and are labelled as such.

---

## What it does

NeuroSense X is a single, accessibility-first Flutter app that runs on-device
(Android / Linux / Windows / macOS) with an optional FastAPI backend. It brings
several assistive modules into one coherent, screen-reader-friendly experience:

- **GestureMind** — on-device hand-gesture and sign-language recognition
  (Indian Sign Language alphabet/words, ASL communication words, and an
  experimental two-way Deaf ↔ speaking conversation bridge with live captions).
- **MindPicture 2.0** — offline open-vocabulary object recognition, book/document
  OCR (read-aloud), color and luminance naming, medicine/banknote/price reading,
  and "find my item" guidance for blind and low-vision users.
- **SafePath 2.0** — continuous on-device obstacle/depth scanning with haptic and
  audible alerts, plus shake-to-open and voice-triggered navigation.
- **BioSense 2.0 & Sound Radar** — environmental sound detection (doorbell,
  fire alarm, siren, baby cry, glass break, etc.) and animal/living-object
  awareness with visual alert banners.
- **Accessibility core** — 8-locale multilingual TTS, audio ducking, an ICE /
  "I cannot speak" quick card, caregiver SOS, and a large-button Simple/Care mode.

All processing is **local-first and privacy-conscious**: the camera and
microphone are never activated silently, data stays on-device unless you
configure a backend, and outputs are labelled as uncertain rather than invented.
See [Privacy](docs/privacy/PRIVACY.md) for details.

> This project is **research-oriented**. Several models are experimental and
> device-unverified; see [Known limitations](docs/KNOWN_LIMITATIONS.md).

---

## Download

Pre-built Android release APKs are published on the
[**GitHub Releases**](https://github.com/rehaanahmed742-crypto/Neurosense/releases)
page (split per ABI — install the `arm64-v8a` build for most modern phones).

---

## Repository map

```
apps/flutter_app/   Flutter app (Android / Linux / Windows / macOS)
engines/python/     Reference MLP + training + export (neurosense_nn)
engines/cpp/        Native inference engine
engines/javascript/ Browser / Node inference engine
backend/fastapi/    Optional REST + streaming API
models/             Manifests, weights, labels (weights are git-ignored)
datasets/           Dataset documentation — no fabricated data
research/           Experiments, evaluation, reports
tests/              Python / C++ / JS / integration tests
scripts/            Environment and build helpers
docs/               Architecture, setup, deployment, privacy
```

## Quick start — what runs today

```bash
# 1. See what is installed and what is missing
bash scripts/check_environment.sh

# 2. Run Python, backend integration, C++, JS, and Flutter test suites
PYTHONPATH=engines/python python3 -m unittest discover -s tests/python -p "test_*.py" -v
PYTHONPATH=.python_pkgs python3 -m unittest discover -s tests/integration -p "test_*.py" -v
ctest --test-dir engines/cpp/build --output-on-failure
node --test tests/javascript/*.test.js
cd apps/flutter_app && flutter analyze --no-pub --no-fatal-infos && flutter test --no-pub --enable-impeller
```

The Python, C++, JavaScript, FastAPI backend, and Flutter accessibility app are all implemented and verified locally (`12` offline models/indices bundled in `apps/flutter_app/assets/`).

## Docs

- [Architecture](docs/architecture/PROJECT_ARCHITECTURE.md)
- [Coding standards](docs/architecture/CODING_STANDARDS.md)
- [Toolchain setup](docs/setup/TOOLCHAIN.md)
- [Commands reference](docs/setup/COMMANDS.md)
- [Model registry](docs/MODEL_REGISTRY.md)
- [Execution status](docs/DEVELOPMENT_EXECUTION_STATUS.md)
- [Final implementation report](docs/FINAL_IMPLEMENTATION_REPORT.md)

## Development status

Implemented & automated-verified across all suites (90 Python, 8 FastAPI integration, 2 C++, 3 JS, 283 Flutter tests); physical-device validation on Android hardware remains owner-verified. See [docs/DEVELOPMENT_EXECUTION_STATUS.md](docs/DEVELOPMENT_EXECUTION_STATUS.md) for verified metrics and asset inventory.

## License

The NeuroSense X source code is released under the **Apache License 2.0** — see
[LICENSE](LICENSE).

Bundled and integrated third-party models, datasets, fonts, and SDKs carry their
own licenses, and **some are non-commercial** (e.g. ESC‑50 `CC BY-NC 3.0`,
Microsoft ASL Citizen `MSRLA`). These model weights are git-ignored here and are
**not** covered by the Apache‑2.0 grant. See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the full per-component
attribution and [`docs/MODEL_REGISTRY.md`](docs/MODEL_REGISTRY.md) for model
details.

## Disclaimer

NeuroSense X is an assistive information tool under active research. It does not
restore eyesight or hearing, does not translate animal language, does not read
thoughts, and does not guarantee physical safety. It is **not** a substitute for
a white cane, guide dog, or other established mobility aid, nor for professional
medical, legal, or safety advice. Model outputs can be wrong or uncertain and are
labelled as such.
