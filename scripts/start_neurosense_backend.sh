#!/usr/bin/env bash
# Safe local development startup for the NeuroSense X backend.
# Never exposes the API key or binds to a public interface.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKEND="$ROOT/backend/fastapi"
PORT="${NEUROSENSE_PORT:-8001}"
# Loopback by default. Set NEUROSENSE_HOST=0.0.0.0 only on a trusted LAN:
# the open-vocabulary endpoint is rate-limited but not token-gated.
HOST="${NEUROSENSE_HOST:-127.0.0.1}"
CRED="${NEUROSENSE_CONFIG_DIR:-$HOME/.config/neurosense}/openai.env"

echo "NeuroSense X backend (local development)"

# The project configuration contains non-secret settings. Load the private
# credential file afterwards so placeholder values cannot mask the secrets.
if [[ -f "$BACKEND/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$BACKEND/.env"
  set +a
fi

if [[ -f "$CRED" ]]; then
  perms=$(stat -c '%a' "$CRED" 2>/dev/null || echo 000)
  if [[ "$perms" != "600" ]]; then
    echo "ERROR: credential file mode is $perms, expected 600. Run: chmod 600 '$CRED'" >&2
    exit 1
  fi
  # The owner-only file holds the Gemini/OpenAI keys and optional dev token.
  # Never print or echo either value.
  set -a
  # shellcheck disable=SC1090
  source "$CRED"
  set +a
  echo "Credential configuration: loaded (value hidden)."
else
  echo "Credential configuration: absent. Open-vocab AI will be unavailable; offline engine unaffected."
fi

export OPENAI_ENABLED="${OPENAI_ENABLED:-false}"
export NEUROSENSE_API_TOKEN="${NEUROSENSE_API_TOKEN:-}"
export NEUROSENSE_PORT="$PORT"

PYTHON="${PYTHON:-python3}"
if ! "$PYTHON" -c 'import fastapi, uvicorn, pydantic_settings, httpx' >/dev/null 2>&1; then
  export PYTHONPATH="$ROOT/.python_pkgs${PYTHONPATH:+:$PYTHONPATH}"
  if ! "$PYTHON" -c 'import fastapi, uvicorn, pydantic_settings, httpx' >/dev/null 2>&1; then
    echo "ERROR: backend dependencies missing. Install backend/fastapi/requirements.txt first." >&2
    exit 1
  fi
fi

if command -v ss >/dev/null 2>&1 && ss -ltn | grep -q ":$PORT "; then
  echo "ERROR: port $PORT is already in use. Set NEUROSENSE_PORT to another value." >&2
  exit 1
fi

echo "Model: ${OPENAI_MODEL:-gpt-6.2-astra} (cloud enabled: $OPENAI_ENABLED)"
echo "Estimated daily budget: ${OPENAI_DAILY_BUDGET_USD:-0} USD (0 = no paid requests allowed; not a hard billing cap)"
echo "Starting local server on http://$HOST:$PORT"
cd "$BACKEND"
exec "$PYTHON" -m uvicorn app.main:app --host "$HOST" --port "$PORT" --log-level warning
