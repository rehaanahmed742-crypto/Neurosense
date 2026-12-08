# NeuroSense X — v0.1.0

**Accessible AI communication and environmental awareness platform.**

First public release of NeuroSense X: a privacy-first, on-device Flutter app that
brings gesture/sign-language recognition, visual assistance, obstacle detection,
and sound awareness into one screen-reader-friendly experience.

> ⚠️ **Research preview.** NeuroSense X is an assistive *information* tool. It
> does **not** restore eyesight or hearing, translate animal language, read
> thoughts, or guarantee physical safety, and it is **not** a substitute for a
> white cane, guide dog, or other mobility aid. Outputs may be uncertain and are
> labelled as such. Several models are experimental and device-unverified.

## Downloads

Android release APKs are split per ABI (smaller downloads). Pick the one for your
device — most modern phones are **arm64-v8a**:

| ABI | File | When to use |
|---|---|---|
| `arm64-v8a` | `app-arm64-v8a-release.apk` | Almost all modern Android phones/tablets |
| `armeabi-v7a` | `app-armeabi-v7a-release.apk` | Older 32-bit ARM devices |
| `x86_64` | `app-x86_64-release.apk` | Emulators / x86 tablets |

Minimum Android SDK: **28 (Android 9)**. Install by opening the APK on the device
(allow install from unknown sources). The APK is signed with the project's debug
key — intended for testing and sideloading, not Play Store distribution.

## Highlights

- **GestureMind** — on-device ISL alphabet/words + ASL communication words, with
  an experimental two-way Deaf ↔ speaking bridge and live captions.
- **MindPicture 2.0** — offline open-vocabulary object recognition, book/document
  OCR read-aloud, color naming, medicine/banknote/price reading, "find my item".
- **SafePath 2.0** — continuous depth/obstacle scanning with haptic + audible
  alerts, shake-to-open and voice navigation.
- **BioSense 2.0 & Sound Radar** — doorbell, fire alarm, siren, baby cry, glass
  break and more, with visual + vibration alerts.
- **Accessibility core** — 8-locale multilingual TTS, audio ducking, ICE quick
  card, caregiver SOS, and large-button Simple/Care mode.

## Privacy

Local-first by design: camera/mic are never activated silently, data stays on
device unless you configure a backend, and nothing is sent to the cloud by
default. See [`docs/privacy/PRIVACY.md`](docs/privacy/PRIVACY.md).

## Licensing

Source code: **Apache License 2.0** (see `LICENSE`). Bundled models/datasets keep
their own licenses — **some are non-commercial** (ESC‑50 `CC BY-NC 3.0`, ASL
Citizen `MSRLA`). See `THIRD_PARTY_NOTICES.md` and `docs/MODEL_REGISTRY.md`.

## Full documentation

Architecture, toolchain, model registry, evaluation reports and known limitations
are in the [`docs/`](docs) folder. Key reads:

- [Architecture](docs/architecture/PROJECT_ARCHITECTURE.md)
- [Model registry](docs/MODEL_REGISTRY.md)
- [Known limitations](docs/KNOWN_LIMITATIONS.md)
- [Development status](docs/DEVELOPMENT_EXECUTION_STATUS.md)

## Verify your download

SHA-256 checksums are listed on the release assets page (`*.sha256` files).
