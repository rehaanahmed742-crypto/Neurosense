# GestureMind OpenAI Setup (Developer)

## 1. Credential (private, manual step)

The previously shared key is compromised and is never recovered or referenced. To configure a replacement:

```bash
python3 scripts/setup_openai_key.py set     # hidden input, stores 0600 outside the repo
python3 scripts/setup_openai_key.py check   # validates without revealing the value
```

The key is stored at `~/.config/neurosense/openai.env` with mode 0600. Rotation = run `set` again.
Removal = `python3 scripts/setup_openai_key.py remove`.

## 2. Backend

```bash
cp backend/fastapi/.env.example backend/fastapi/.env   # then edit placeholders only
bash scripts/start_neurosense_backend.sh
```

The script verifies dependencies, credential mode, port availability, prints the local URL, and binds to
`127.0.0.1` only. It never opens a firewall port. Default port is 8001 (`NEUROSENSE_PORT` to change).

## 3. Android connection

Set GestureMind → Settings → AI Engine → OpenAI Cloud (or Hybrid), grant consent, and enter:

- Backend address: `http://<developer-machine-LAN-IP>:8001` (e.g. `http://192.168.1.2:8001`)
- Backend access token: the `NEUROSENSE_API_TOKEN` you configured in `backend/fastapi/.env`

`localhost` on Android means the phone itself, not your computer. Both devices must be on the same Wi-Fi.
Do not expose the backend publicly. HTTPS is required for any non-local deployment.

## 4. Enabling paid requests

Cloud requests are blocked until BOTH: `OPENAI_ENABLED=true`, a valid key is present, and
`OPENAI_DAILY_BUDGET_USD > 0`. Prices are owner-supplied via `OPENAI_INPUT_USD_PER_1M` /
`OPENAI_OUTPUT_USD_PER_1M` (0 = unknown, not free). No cost is incurred by the automated tests.
