# GestureMind OpenAI Setup (Developer)

## 1. Private credentials

Revoke any exposed API key in the OpenAI account and create a replacement. In a
private terminal, run:

```bash
python3 scripts/setup_openai_key.py set              # hidden input
python3 scripts/setup_openai_key.py generate-token   # generate a token if one is not present
python3 scripts/setup_openai_key.py check            # format and permissions only
```

Both credentials are stored in `~/.config/neurosense/openai.env`, outside the
repository, with mode 0600. The config directory must be on a filesystem that
enforces Unix permissions; a gitignored file on exFAT does not provide that
protection. The key remains on the backend and is never sent to the Android app.
The generated development token is separate and is entered into the app. To view
that token on a private terminal, run `python3 scripts/setup_openai_key.py show-token`;
do not paste it into chat or commit it. `set` preserves an existing development
token, `generate-token` refuses to replace one, and `remove` deletes the OpenAI
key while retaining any development token.

## 2. Backend

Copy `backend/fastapi/.env.example` to `backend/fastapi/.env` and set the chosen
model, the authorized daily budget, and the model's verified input and output
prices there. Set `OPENAI_ENABLED=true` only when ready. Keep keys and tokens
out of this project file. Verify current prices at
https://openai.com/api/pricing/; zero prices represent unknown cost, not free use.

```bash
bash scripts/start_neurosense_backend.sh
```

The script loads project settings before the private credential file, validates
credential permissions, and binds to `127.0.0.1:8001` by default. It does not
listen on the LAN. `NEUROSENSE_PORT` can change the port.

## 3. Android connection over USB

Enable USB debugging, connect and authorize the phone, and check that
`adb devices` lists it as `device`. While the backend runs, forward its port:

```bash
adb reverse tcp:8001 tcp:8001
```

In GestureMind settings, select OpenAI Cloud (or Hybrid), use
`http://127.0.0.1:8001` as the backend address, enter the development token,
and grant consent. This URL uses the USB reverse tunnel to reach the machine's
loopback server; without the tunnel Android's localhost is the phone itself.
For another backend port, use the same port on both sides of `adb reverse` and
in the app address. Disconnecting or restarting the device may require the
reverse command again.

## 4. Cost and validation

A zero daily budget blocks paid requests. A positive app budget is an estimate,
not a guaranteed billing cap: accounting is held in memory, resets on restart,
and may miss concurrent or failed requests. Set provider-side spending limits
where available and monitor actual billing. The mocked tests do not establish
real OpenAI access or ISL translation accuracy.
