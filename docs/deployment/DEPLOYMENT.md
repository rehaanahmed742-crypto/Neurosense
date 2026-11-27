# NeuroSense X — Deployment & Distribution Guide

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**App ID:** `com.neurosense.neurosense_x` (`minSdk = 28`, `compileSdk = 37`)

---

## 1. Prerequisites & Environment

On this machine, source the NeuroSense X environment script before running Flutter/Gradle commands:

```bash
source "/home/irfan/Antigravity projects/neurosense-x-resume/env.sh"
```

This configures:
- `JAVA_HOME=/storage/jdk21`
- `ANDROID_HOME=/storage/Android/Sdk`
- `GRADLE_USER_HOME=/storage/.gradle`
- `PUB_CACHE=/storage/.pub-cache`
- `flutter`, `dart`, `java`, and `adb` on `PATH`

> **Disk safety:** Keep `/storage/.gradle` and `apps/flutter_app/build` incremental; do not run `flutter clean` when `/` free space is low.

---

## 2. Bundled Model Assets

Verify all required offline assets exist under `apps/flutter_app/assets/` before building:
1. `assets/mediapipe/hand_landmarker.task` (MediaPipe HandLandmarker — see `docs/setup/MEDIAPIPE_MODEL.md`)
2. `assets/models/hagridv2-singlehand-mlp-v1.json` (HaGRIDv2 11-class generic gesture MLP)
3. `assets/models/object_detector.tflite` (EfficientDet-Lite0 COCO — see `docs/setup/MEDIAPIPE_OBJECT_MODEL.md`)
4. `assets/models/biosense-esc50-mlp-v1.json` (ESC-50 10-class experimental animal audio MLP)
5. `assets/models/midas_v2_1_small.tflite` (MiDaS v2.1 Small relative disparity — see `docs/setup/MIDAS_DEPTH_MODEL.md`)
6. `assets/models/isl-bimanual-mlp-v1.json` (ISL static alphabet/number bimanual MLP)
7. `assets/models/isl-temporal-seq-v1.json` (ISL isolated-word temporal sequence MLP)

---

## 3. Android Builds (APK & App Bundle)

```bash
cd apps/flutter_app

# Incremental Debug APK (for local ADB / Wi-Fi LAN verification)
flutter build apk --debug --no-pub

# Release APK (for sideload distribution)
flutter build apk --release --no-pub

# Android App Bundle (for Google Play distribution)
flutter build appbundle --release --no-pub
```

Outputs:
- Debug APK: `apps/flutter_app/build/app/outputs/flutter-apk/app-debug.apk`
- Release APK: `apps/flutter_app/build/app/outputs/flutter-apk/app-release.apk`
- Release AAB: `apps/flutter_app/build/app/outputs/bundle/release/app-release.aab`

> **Signing note:** `build.gradle.kts` currently uses debug signing for release builds (`signingConfigs.getByName("debug")`) until a private upload keystore (`android/key.properties`, git-ignored) is configured for Play Store release.

---

## 4. Installing on an Android Phone

### Option A — Over USB (`adb`)
```bash
adb devices -l
adb install -r apps/flutter_app/build/app/outputs/flutter-apk/app-debug.apk
```

### Option B — Over Local Wi-Fi (LAN APK Server)
```bash
neurosense-resume --serve-only
```
Open the printed LAN URL (e.g. `http://192.168.1.2:8080`) on your Android browser on the same Wi-Fi network, download `app-debug.apk`, and allow *Install unknown apps* if prompted.

---

## 5. Linux Desktop Build

```bash
cd apps/flutter_app
flutter build linux --release --no-pub
```

Output bundle: `apps/flutter_app/build/linux/x64/release/bundle/neurosense_x`

> Note: Live Android Camera2/MediaPipe/MiDaS TFLite pipelines remain Android-gated (`Unsupported` state on desktop), while local Research Lab, ISL Reference/Learn, SharedContext text/TTS, VisualMemory, and Settings operate normally on Linux desktop.

---

## 6. Optional FastAPI Backend (Docker / Local)

```bash
docker compose up --build
```
The mobile app operates 100% offline-first without requiring the backend server.
