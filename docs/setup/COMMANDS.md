# Commands reference

All commands are run from the repository root.

## Inspect environment
```bash
bash scripts/check_environment.sh
```

## Python reference engine
```bash
python3 scripts/export_parity_fixture.py
python3 -m unittest discover -s tests/python -v
```

## Training pipeline (no dataset is bundled)

The engine package is not installed into the system Python; set `PYTHONPATH`,
or run `pip install -e engines/python` if you prefer an editable install.

```bash
PYTHONPATH=engines/python python3 -m neurosense_train.cli validate --config research/experiments/your_config.json
PYTHONPATH=engines/python python3 -m neurosense_train.cli run --config research/experiments/your_config.json --root .
python3 scripts/verify_exported_model.py models/manifests/your-model.json
python3 -m unittest discover -s tests/python -p 'test_training_*.py' -v
```

`validate` checks the dataset; `run` does nothing but report `no_dataset` when
the configured file is missing. Copy `research/experiments/template_config.json`
and fill in a documented, licensed dataset before running a real experiment.

## Flutter release build

```bash
flutter build apk --release
```

Output: `apps/flutter_app/build/app/outputs/flutter-apk/app-release.apk`.
Note: `flutter_tts` 4.2.5 (latest) still applies the Kotlin Gradle Plugin;
Flutter emits an upstream warning. This cannot be fixed without replacing the
plugin, so it is documented rather than hidden.

## BioSense baseline (ESC-50 animal subset)

```bash
PYTHONPATH=engines/python python3 scripts/prepare_biosense.py --archive /path/ESC-50-master.zip
PYTHONPATH=engines/python python3 -m neurosense_train.cli run \
  --config research/experiments/biosense_esc50_baseline.json --root .
python3 scripts/verify_exported_model.py models/manifests/biosense-esc50-mlp-v1.json
python3 -m unittest discover -s tests/python -p 'test_bio_features.py' -v
```

ESC-50 is CC BY-NC 3.0 — non-commercial research only. No commercial-use
clearance is claimed.

## ISL pipelines (Alphabet & Isolated Words)
```bash
PYTHONPATH=engines/python python3 scripts/export_isl_parity_fixture.py
PYTHONPATH=engines/python python3 scripts/prepare_isl_alphabet.py
PYTHONPATH=engines/python python3 -m neurosense_isl.pipeline run \
  --config research/experiments/isl_alphabet_baseline.json --root .
python3 scripts/verify_exported_model.py models/manifests/isl-bimanual-mlp-v1.json

PYTHONPATH=engines/python python3 scripts/prepare_include50.py --stream-zenodo
PYTHONPATH=engines/python python3 -m neurosense_isl.temporal_pipeline run \
  --config research/experiments/isl_include50_temporal.json --root .
python3 scripts/verify_exported_model.py models/manifests/isl-temporal-seq-v1.json
```

## C++ engine
```bash
cmake -S engines/cpp -B engines/cpp/build -DCMAKE_BUILD_TYPE=Release
cmake --build engines/cpp/build -j2
ctest --test-dir engines/cpp/build --output-on-failure
./engines/cpp/build/infer tests/fixtures/model_parity.json tests/fixtures/inputs_parity.json
```

## JavaScript engine
```bash
node --test tests/javascript/
node engines/javascript/tools/infer.js tests/fixtures/model_parity.json tests/fixtures/inputs_parity.json
```

## Backend (local SQLite)
```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r backend/fastapi/requirements.txt
uvicorn app.main:app --app-dir backend/fastapi --reload
python -m unittest discover -s tests/integration -v
```

## Backend (Docker + PostgreSQL)
```bash
docker compose up --build
```

## Flutter (NOT AVAILABLE YET — requires SDK install approval)
```bash
cd apps/flutter_app
flutter pub get
flutter analyze
flutter test
flutter build apk --release
flutter build appbundle --release
```

## Git
```bash
git status --short
git add -A && git commit -m "Description of change"
```
