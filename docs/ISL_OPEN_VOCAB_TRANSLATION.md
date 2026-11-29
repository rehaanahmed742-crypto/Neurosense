# GestureMind open-vocabulary ISL translation (new default)

## Why

The previous default was `isl-continuous-translator-v1/v6`, a closed-set
seq2seq classifier trained on ~100 ISL-CSLTR sentences. Any out-of-vocabulary
sign was forced into the nearest memorised sentence, producing unrelated
output such as *"Pour some more water into the room."*

The new default translates **arbitrary real-world ISL** with a multimodal
VLM. The closed-set model remains available as an explicit
**Offline (ISL-CSLTR 100-Sentence Demo)** toggle.

## Architecture

```
Camera / decoded video frames
  -> Signing Activity Detector (SAD): hands visible + motion-aware segmenter active
  -> Keyframe sampler: ~5 FPS, <=6 frames per window, 384-512px, 0.5s overlap
  -> POST /v1/isl/translate (base64 frames + last 2 confirmed sentences)
  -> Gemini Flash via swappable VisionProvider (generateContent, strict JSON schema)
  -> draft gate: is_signing && confidence >= 0.70 && not a duplicate
  -> Live Draft (partial) or Uncertain (no text)
  -> user confirmation is still required for transcript / TTS
```

### Provider abstraction

`backend/fastapi/app/gemini_integration/provider.py` defines
`VisionProvider` and a `build_provider(name, ...)` factory. The default
`GeminiVisionProvider` uses plain `httpx` against
`{GEMINI_BASE_URL}/models/{GEMINI_MODEL}:generateContent` with
`x-goog-api-key`. Swap model/endpoint with configuration or inject another
provider; no SDK dependency is required.

Strict response schema (`isl-open-vocab-v1`):

```json
{"is_signing": true, "glosses": ["WHERE", "STATION"],
 "english": "Where is the station?", "confidence": 0.92}
```

The server rejects extra keys, bad types and out-of-range confidence, and
forces `english=""`, `confidence=0.0` whenever `is_signing` is false or no
English text is present. It never invents a sentence for unclear/cut-off/non-ISL
input.

### Endpoints

- `GET /v1/isl/availability` — public capability info (no secrets).
- `POST /v1/isl/translate` — rate-limited; body:
  `{"frames": [{"data": "...", "mime": "image/png", "timestamp_ms": 0}], "previous_english": ["..."]}`.
  Response includes `accepted`, `status` (`idle|draft|uncertain`), `reason`,
  `glosses`, `english`, `confidence`, `model`, `prompt_version`, `latency_ms`.

### Configuration

Non-secret settings live in `backend/fastapi/.env` (see `.env.example`):
`GEMINI_MODEL` (default `gemini-3.1-flash-lite`), `GEMINI_BASE_URL`,
`GEMINI_ENABLED`, `GEMINI_TIMEOUT_SECONDS`, `GEMINI_MAX_FRAMES`,
`GEMINI_MIN_CONFIDENCE`, `OPEN_VOCAB_DEFAULT`.

`GEMINI_API_KEY` belongs in the private 0600 credential file
`~/.config/neurosense/openai.env`, loaded by
`scripts/start_neurosense_backend.sh`. It is never committed or sent to the
client. Without a key, `/v1/isl/availability` reports `open_vocab_ready=false`
and the app falls back to explicit Offline mode.

### Phone on the same Wi-Fi (trusted LAN only)

The script binds to `127.0.0.1` by default. To let a phone reach the backend
over Wi-Fi instead of USB:

```bash
NEUROSENSE_HOST=0.0.0.0 /run/media/irfan/0ADF-7DAE/neurosense-x/scripts/start_neurosense_backend.sh
# find the PC's LAN IP with: ip -4 addr show scope global
```

Then set the app's backend address to `http://<LAN-IP>:8001`. The client
accepts plain HTTP only for loopback and RFC1918 private addresses; public
HTTP is rejected and HTTPS is required outside a trusted LAN.

**Security:** the open-vocab endpoint is rate-limited per `X-User-Id` but is
not token-gated, so anyone on that Wi-Fi can spend Gemini credits. Only do
this on a trusted network; prefer `adb reverse tcp:8001 tcp:8001` with USB
when possible.

## Browser UI (no phone cable needed)

The native Flutter app cannot run in a browser (camera / MediaPipe / TTS /
platform channels are Android-only). A thin web front-end for the same
translation service is available at:

```
http://192.168.1.2:8001/web
```

Open it on the phone's browser, choose an ISL video (max 60 s) and tap
**Translate**. Keyframes are sampled server-side with ffmpeg (5 FPS, 512 px),
sent through the same `/v1/isl/translate` gate, and shown as timestamped
drafts. Unlike the native app, the **whole video is uploaded to this PC** —
use only clips you are comfortable sending to the local backend.

The APK download page remains at `http://192.168.1.2:8002/`.

## Offline fallback hardening

- `engines/python/neurosense_isl/multimodal_features.py` normalises pose and
  hand points relative to shoulder midpoint/span (`isl-multimodal-holistic-v1`).
  The Flutter live path now runs `PoseLandmarker` and feeds real pose into the
  115-dim feature vector instead of `pose: null`.
- `engines/python/neurosense_isl/offline_hardening.py` adds:
  - `interpolate_hand_dropouts()` — linear interpolation of 1-3 frame `0h`/`1h`
    dropouts; windows with >5 consecutive missing hand frames are paused.
  - `strict_oov_gate()` — top-1 >= 0.80, top-1/top-2 margin >= 0.35, and the
    same class winning at least 2 consecutive sliding windows.
- The Flutter offline path keeps the trained OOD head + sanity guard; the two
  gates are complementary.

## On-device Ishara word recognition (native app)

The Android app now also bundles the MIT-licensed
[Ishara](https://github.com/pajiala99/ishara) 315-word ISL Transformer
(`assets/ishara/isl_transformer.onnx` + `isl_meta.json`) and runs it through
`onnxruntime` via `dart:ffi`. GestureMind's existing MediaPipe hand and pose
sessions feed the same shoulder-normalised, aspect-corrected, 64-frame feature
layout used by Ishara's Python/browser ports. Results (top-5 words and
confidence) appear in the **Ishara ISL Words (On-Device)** card in Live
Conversation; the user can explicitly add the top word to the confirmed
transcript. It recognises isolated words only, never full sentences, and never
auto-speaks a draft.

The same model/assets are exposed in the browser build's **Words** tab.

Attribution: Ishara © the repository contributors, MIT licence.

Build note: `onnxruntime` 1.4.1 ships an `android/build.gradle` pinned to
`compileSdkVersion 33`, which is incompatible with its AndroidX 1.4.1
dependency. For a fresh checkout, either patch that line in
`$PUB_CACHE/hosted/pub.dev/onnxruntime-1.4.1/android/build.gradle` to `37`, or
vendor the plugin and commit the patched file. The root `android/build.gradle.kts`
also raises library compileSdk to 37, but the plugin's own Groovy file wins.

## Verification

```bash
# Backend / provider + draft gate (no network)
PYTHONPATH=.python_pkgs python3 -m unittest \
  tests.integration.test_open_vocab_backend -v

# Offline hardening (normalization, dropout, OOV gate)
PYTHONPATH=engines/python python3 -m unittest \
  tests.python.test_offline_hardening -v

# Flutter unit tests
cd apps/flutter_app
flutter test --no-pub --enable-impeller \
  test/unit/open_vocab_isl_service_test.dart \
  test/unit/recorded_video_open_vocab_test.dart
```

All tests use injected fake posters/providers; they never call a paid API.
