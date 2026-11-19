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
