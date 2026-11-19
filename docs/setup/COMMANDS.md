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
