# MediaPipe Hand Landmarker model — acquisition and verification

The GestureMind camera pipeline uses Google's official Hand Landmarker, never
the application's own weights.

## Source (verified 2026-11-19)

- Official asset: `https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task`
- Pinned SHA-256 in Google's official package (` VisionModels.handLandmarker` in
  the `mediapipe_vision` repository): `fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1`
- File size: **7,819,105 bytes (7.46 MiB)**

## Reproducible acquisition

```bash
mkdir -p apps/flutter_app/assets/mediapipe
curl -L -o apps/flutter_app/assets/mediapipe/hand_landmarker.task \
  "https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task"
sha256sum apps/flutter_app/assets/mediapipe/hand_landmarker.task
```

Expected output of `sha256sum`:

```
fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1
```

On macOS use `shasum -a 256`, on Windows use `certutil -hashfile ... SHA256` or
`Get-FileHash`.

## Verification performed on 2026-11-19

Actual SHA-256 after download:

```
fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1
```

It **matches the official pinned checksum**; the file was accepted.

## Rules

- The binary is **Git-ignored** (`apps/flutter_app/assets/mediapipe/`) and is
  never committed.
- The model is bundled at **build time**; the app never downloads it at runtime.
- If the checksum does not match, delete nothing you do not need and ask before
  proceeding — the model must match the official pinned asset exactly.
- Do not substitute alternative models without explicit approval.
- `flutter` asset declaration is already in `pubspec.yaml` under `flutter: assets:`.

## Licence

The Hand Landmarker task bundle is distributed by Google under Google's model
terms; attribution and the exact provenance above satisfy research use. This
project does not claim any licence rights of its own over the Google model.
