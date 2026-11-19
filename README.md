# NeuroSense X

An open, privacy-conscious, research-oriented accessibility platform built as
one shared Flutter application plus a small, transparent neural-network engine.

> **Important:** NeuroSense X is an assistive information tool. It does **not**
> restore eyesight, read thoughts, translate animal language, or guarantee
> physical safety. It does not replace a white cane, guide dog or other
> established mobility aid. Outputs may be uncertain and are labelled as such.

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

# 2. Run the Phase 1 foundation test
python3 -m unittest discover -s tests/python -v
```

The Python, C++ and JavaScript engines and the backend are implemented in later
phases (see `docs/DEVELOPMENT_ROADMAP.md`). Flutter source is authored before the
SDK is installed, but **compiling the app and producing APK/AAB requires the
Flutter + Android SDKs**, which are not installed in this environment yet.

## Docs

- [Architecture](docs/architecture/PROJECT_ARCHITECTURE.md)
- [Coding standards](docs/architecture/CODING_STANDARDS.md)
- [Toolchain setup](docs/setup/TOOLCHAIN.md)
- [Roadmap](docs/DEVELOPMENT_ROADMAP.md)
- [Development log](docs/DEVELOPMENT_LOG.md)

## Development status

Phase 1 (Foundation) — in progress. See the development log for verified facts.
