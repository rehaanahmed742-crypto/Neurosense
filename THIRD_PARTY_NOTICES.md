# Third-Party Notices

NeuroSense X bundles and depends on a number of third-party models, datasets,
fonts, SDKs, and software libraries. This file records their licenses and
provenance. It is provided for attribution and compliance; it does **not** change
the license of NeuroSense X's own source code (see [LICENSE](LICENSE), which is
the Apache License 2.0).

> **Important — mixed licensing of bundled models.** Some bundled models and
> datasets are **non-commercial** (e.g. ESC‑50 `CC BY-NC 3.0`, Microsoft ASL
> Citizen `MSRLA`). The Apache‑2.0 license on the NeuroSense X source code does
> **not** grant rights to those model weights. Review each entry below before any
> redistribution or commercial use. Model weights are git-ignored in this
> repository and must be obtained from their upstream sources under the terms
> listed here.

---

## 1. Bundled on-device models & assets

These assets are placed under `apps/flutter_app/assets/` (most `.tflite`/
`.task` model binaries are git-ignored and must be fetched from upstream per the
linked setup docs).

| Asset (path) | Component | License | Source / Notes |
|---|---|---|---|
| `assets/mediapipe/hand_landmarker.task` | MediaPipe Hand Landmarker | Apache License 2.0 | Google MediaPipe — `docs/setup/MEDIAPIPE_MODEL.md` |
| `assets/mediapipe/pose_landmarker_lite.task` | MediaPipe Pose Landmarker Lite | Apache License 2.0 | Google MediaPipe |
| `assets/models/object_detector.tflite` | EfficientDet‑Lite0 (COCO, 320×320) | Apache License 2.0 | TensorFlow Lite model garden / LiteRT community — `docs/setup/MEDIAPIPE_OBJECT_MODEL.md` |
| `assets/models/yamnet.tflite` | YAMNet (AudioSet, 521 classes) | Apache License 2.0 | Google AudioSet YAMNet |
| `assets/models/mobileclip_s2_image.tflite` | MobileCLIP‑S2 image encoder | Apache License 2.0 | Apple `ml-mobileclip` — `docs/setup/MOBILECLIP_MODEL.md` |
| `assets/models/mindpicture_vocab_index_v1.json` | Open-vocab text embedding index (derived from MobileCLIP) | Apache License 2.0 | Derived from MobileCLIP text encoder |
| `assets/models/midas_v2_1_small.tflite` | MiDaS v2.1 Small (relative depth) | MIT License | `isl-org/MiDaS` — `docs/setup/MIDAS_DEPTH_MODEL.md` |
| `assets/models/depth_anything_v2_metric_vkitti_small.tflite` | Depth Anything V2 (metric, VKITTI) | Apache License 2.0 | `docs/setup/METRIC_DEPTH_MODEL.md` |
| `assets/models/depth_anything_v2_metric_hypersim_small.tflite` | Depth Anything V2 (metric, Hypersim) | Apache License 2.0 | `docs/setup/METRIC_DEPTH_MODEL.md` |
| `assets/models/hagridv2-singlehand-mlp-v1.json` | Generic gesture MLP (11 classes) | Dataset: HaGRIDv2 `CC BY-SA 4.0` (variant); weights trained by project | See `docs/MODEL_REGISTRY.md` |
| `assets/models/biosense-esc50-mlp-v1.json` | Environmental sound MLP (10 classes) | Dataset: ESC‑50 `CC BY-NC 3.0` — **non-commercial research only** | See `docs/MODEL_REGISTRY.md` |
| `assets/models/isl-bimanual-mlp-v1.json` | ISL alphabet/digits MLP (36 classes) | Dataset: Singh et al. 2022 `CC BY 4.0` | See `docs/MODEL_REGISTRY.md` |
| `assets/models/isl-temporal-seq-v1.json` | ISL isolated-word model (50 words) | Dataset: AI4Bharat INCLUDE‑50 `CC BY 4.0` | See `docs/MODEL_REGISTRY.md` |
| `assets/models/isl-proto-encoder-v1.json` | ISL prototype encoder | Dataset: AI4Bharat INCLUDE‑50 `CC BY 4.0` | See `docs/MODEL_REGISTRY.md` |
| `assets/models/asl-temporal-seq-v1.json` | ASL communication-words model (36 words) | Dataset: Microsoft ASL Citizen `MSRLA` — **non-commercial research** | See `docs/MODEL_REGISTRY.md` |
| `assets/models/asl-proto-encoder-v1.json` | ASL prototype encoder | Dataset: Microsoft ASL Citizen `MSRLA` — **non-commercial research** | See `docs/MODEL_REGISTRY.md` |
| `assets/models/isl-continuous-translator-v*.json` | ISL continuous sentence translator (closed-set, 100 sentences) | Dataset: ISL‑CSLTR + INCLUDE‑50 `CC BY 4.0` | See `docs/MODEL_REGISTRY.md` |
| `assets/ishara/isl_transformer.onnx` | ISL transformer inference model | Trained by project from ISL datasets above | See `docs/ISL_TRANSLATION_MODEL_CARD.md` |
| `assets/fonts/Roboto-*.ttf` | Roboto typeface (Light/Regular/Medium/Bold) | Apache License 2.0 | Google Fonts |

Full model inventory, SHA‑256 checksums, and evaluation status are documented in
[`docs/MODEL_REGISTRY.md`](docs/MODEL_REGISTRY.md). Dataset licensing research is
in [`docs/ISL_DATASET_RESEARCH.md`](docs/ISL_DATASET_RESEARCH.md) and
[`docs/ISL_TRANSLATION_DATASET_RESEARCH.md`](docs/ISL_TRANSLATION_DATASET_RESEARCH.md).

## 2. Android SDK components

| Component | License | Notes |
|---|---|---|
| `org.tensorflow:tensorflow-lite:2.16.1` | Apache License 2.0 | On-device TFLite runtime |
| `com.google.mlkit:text-recognition:16.0.1` | Google ML Kit Terms of Service | On-device Latin OCR; free on-device use |
| AndroidX / Jetpack / Kotlin stdlib | Apache License 2.0 | Bundled transitively |

## 3. Flutter / Dart packages

All Dart and Flutter packages resolved in `pubspec.lock` are distributed under
permissive licenses (Apache‑2.0, MIT, BSD‑2/3‑Clause). Notable direct
dependencies include: `flutter_riverpod`, `go_router`, `google_fonts`,
`flutter_svg`, `sqflite`, `shared_preferences`, `camera`,
`permission_handler`, `speech_to_text`, `flutter_tts`, `mediapipe_vision`,
`record`, `sensors_plus`, `dio`, `onnxruntime`, `image_picker`. The full list with
versions and license metadata is available in `pubspec.lock` and via
`flutter pub deps`.

## 4. Python engines, backend, and tooling

The `engines/python`, `backend/fastapi`, and `scripts` components use Python
packages (FastAPI, Uvicorn, Pydantic, NumPy, PyTorch, etc.), each under its own
permissive or open-source license (Apache‑2.0, MIT, BSD). Installed package
licenses are retained in the respective package metadata when those environments
are provisioned.

---

If you believe an attribution is missing or incorrect, please open an issue and
it will be corrected.
