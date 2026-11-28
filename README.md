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
