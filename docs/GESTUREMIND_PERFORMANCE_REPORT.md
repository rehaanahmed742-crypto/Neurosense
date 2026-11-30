# GestureMind performance status

No camera FPS, landmark FPS, end-to-end latency, Android memory, battery use or physical-device measurements were performed. The build snapshot has ordered landmark buffers, asynchronous worker code, session generation checks, local/online services and recorded-video UI; these are implementation observations, not performance guarantees.

Measure on the owner's approved devices with the same inputs and consent settings, recording camera FPS, landmark processing FPS, model latency percentiles, subtitle latency and peak memory. The snapshot's recorded-video offline service requires an injected landmark source; without one it reports no decoder, so video translation must not be claimed as functional end to end without further integration.

---

## Previous project report (preserved)

# GestureMind Performance & Camera Layout Report

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Date:** 2026-11-28  
**Verification Scope:** Host Dart VM benchmarks, Flutter Impeller widget/unit regression tests (mocked camera/MediaPipe plugins). **Physical Android device FPS, thermal behavior, and end-to-end camera latency remain unverified until owner testing on hardware.**

---

## 1. Confirmed Root Causes

### A. Camera Preview Sizing & Cropping
1. **Oversized header:** `_buildHeader` in `gesturemind_screen.dart` consumed ~240–320 dp vertically in Live mode (2-line subtitle, Start button, dual `SegmentedButton` rows, readiness pill, task mode chips, and landmark chip).
2. **Double height compression:** `_buildLiveContent` placed `_preview` inside `Expanded(flex: 7)` vs `_predictionPanel` in `Expanded(flex: 5)`. After `AppShell` navigation bars and the ~280 dp header, the preview shrunk to ~190–220 dp tall on `360×780` portrait screens; when `textScale > 1.3` or `maxHeight < 520`, `_buildScrollableLiveContent` hardcoded `SizedBox(height: 240)` with `Padding(horizontal: 12)`.
3. **Cover-only cropping:** `PreviewTransform.fit` only supported `cover` fit, cropping >50% of the vertical camera frame on short-wide viewports or cutting off side hands in two-handed ISL/ASL signing.
4. **Wide layout:** Landscape/tablet views (`maxWidth >= 700`) gave the camera only 58% width (`flex: 7/12`), and no full-screen preview mode or collapsible settings sheet existed.

### B. Real-Time Pipeline & UI Lag
1. **Unbounded synchronous YUV→RGBA conversion on the UI isolate:** `GestureMindController._onFrame` called `yuv420ToRgba` synchronously on **every camera frame (~30 FPS)** before `mediapipe_vision`'s `LiveStreamLimiter` could drop busy frames. Each `640×480` frame allocated a fresh `1.23 MB` `Uint8List` (`~37 MB/s` GC churn) and performed `921,600` floating-point divisions (`(num / 256).floor()`) on the main UI thread.
2. **Redundant alpha channel:** CPU `NativeHandLandmarker` accepts `VisionPixelFormat.rgb` (3 bytes/px), whereas `yuv420ToRgba` sent 4 bytes/px (+33% isolate/FFI copy overhead).
3. **Full-screen widget rebuilds:** `GestureMindScreen` called `setState(() {})` on every throttled controller tick (`10 Hz`), rebuilding `CameraPreview`, headers, composer, and two-way bridge together, while `_LandmarksPainter` lacked value equality on `PreviewTransform` (`shouldRepaint` always returned `true`).
4. **Large JSON manifest parsing on UI isolate:** `isl-temporal-seq-v1.json` (`12 MB`) and `isl-proto-encoder-v1.json` (`23 MB`) were parsed via synchronous `jsonDecode` on the UI thread when switching to ISL/ASL Words or 10K Prototype mode.

---

## 2. Implemented Optimizations

1. **Camera-First Responsive Layout (`gesturemind_screen.dart`):**
   - Replaced the ~280 dp header with a compact responsive header + single-line horizontal task chip strip.
   - Portrait viewport allocates **full available width** and **60% of usable viewport height** (`clamp(300, 560)` dp; `68%` on short landscape viewports), verified at `360×780` (`>= 340` dp wide, `~58%` of total screen height) and `960×600` landscape.
   - Added `PreviewFitMode.contain` (default, prevents cropping two-handed ISL/ASL signs) and `PreviewFitMode.cover` toggle inside the camera overlay, optional framing guide, and full-screen immersive preview (`_FullScreenGesturePreview`).
   - Moved confidence chips, fit selector, framing guide toggle, auto-TTS toggle, and live diagnostics into a collapsible **Settings & Diagnostics Sheet**.
   - Eliminated the duplicate `Candidate sign ready` box when camera is active and added direct `Edit` composed text support.
2. **Bounded Latest-Frame Adaptive Scheduler (`frame_scheduler.dart` + `gesturemind_controller.dart`):**
   - `LatestFrameScheduler` enforces `maxInFlight = 1`, drops busy/throttled frames *before* YUV conversion, adapts dispatch interval (`45–220 ms`) from EMA native inference latency, recovers from stalled native callbacks (`1500 ms` timeout), and discards out-of-order/stale results.
   - Reuses a single preallocated RGB buffer (`_reusableRgbBuffer`) and adapts `maxDimension` (`640` → `480` when EMA latency > `90 ms`).
3. **Fixed-Point Integer YUV→RGB (`camera_frame_conversion.dart`):**
   - Added `yuv420ToRgb` using integer bit-shifts (`>> 8`), branchless clamping, reusable output buffer, and 25% smaller `VisionPixelFormat.rgb` payloads.
4. **Targeted Flutter Rendering (`gesturemind_screen.dart` & `preview_transform.dart`):**
   - Isolated `CameraPreview` inside `RepaintBoundary` (`child` of `ValueListenableBuilder`, never recreated during landmark streams).
   - Isolated `_LandmarksPainter` inside its own `RepaintBoundary` driven by `controller.overlayListenable`, with `PreviewTransform.==` / `hashCode` so `shouldRepaint` only triggers on real changes.
   - Driven recognition cards via `controller.predictionListenable` and diagnostics via 500 ms throttled `controller.performanceListenable`.
5. **Background Isolate JSON Parsing (`isl_inference_service.dart`, `isl_prototype_service.dart`):**
   - Manifests `> 512 KB` (`12 MB` temporal, `23 MB` prototype) decode in a background isolate via `compute()`.

---

## 3. Measured Host Benchmarks (x86-64 Linux Dart VM — Not Physical Android)

| Operation | Before (Baseline) | After (Optimized) | Measured Improvement |
|---|---|---|---|
| `640×480` YUV420 conversion (per converted frame) | `4.401 ms` (`yuv420ToRgba`, float div, `1.23 MB` alloc/frame) | `2.538 ms` (`yuv420ToRgb`, int `>> 8`, `0.92 MB` reused buffer) | **`1.73×` faster**, **0 per-frame alloc**, **-25% payload** |
| Adaptive high-latency `640×480` → `320×240` (`maxDimension=480`) | `4.401 ms` (`1.23 MB`) | `0.980 ms` (`0.23 MB` reused buffer) | **`4.49×` faster**, **-81% payload** |
| `yuv420ToRgba` compatibility path (`640×480`) | `4.401 ms` | `2.967 ms` (int `>> 8`) | **`1.48×` faster** |
| Busy/throttled frame overhead in `_onFrame` | Full YUV→RGBA conversion on every 30 FPS frame | Early drop in `LatestFrameScheduler` (`0` conversion) | **100% conversion eliminated on dropped frames** |
| HaGRIDv2 42-dim MLP inference | `114.8 µs` (`10 ms` load) | Cached across start/stop | **Reused (`0 ms` reload)** |
| ISL 93-dim bimanual MLP inference | `206.8 µs` (`11 ms` load) | Cached in service | Unchanged |
| ISL `30×93` temporal MLP inference (`12 MB` manifest) | `2.101 ms` (`97 ms` UI-thread load) | `compute()` background isolate load | **0 ms UI-thread JSON parse block** |
| ISL 10K-ready prototype encoder (`23 MB` manifest) | `1.901 ms` (`191 ms` UI-thread load; `10–12 ms` at 10K protos) | `compute()` background isolate load | **0 ms UI-thread JSON parse block** |

---

## 4. Automated Test Verification (2026-11-28)

- `flutter analyze --no-pub --no-fatal-infos`: **0 errors, 0 warnings**
- GestureMind targeted suite (`preview_transform_test.dart`, `frame_scheduler_test.dart`, `gesturemind_controller_test.dart`, `isl_features_test.dart`, `gesturemind_screen_test.dart` with `--enable-impeller`): **51 / 51 passed** (plus full `flutter test --no-pub --enable-impeller`: **299 / 299 passed**)
- Includes regression coverage for short landscape phone (`780×360` at `2.0x` textScale), small portrait phone (`320×568` at `1.5x` textScale), rapid async ISL task switching (`_ensureIslLoaded` chaining), `switchCamera` session reset, and 1.5s TTS cooldown / ISL auto-speech suppression.
- **Device-Unverified:** Physical Android camera FPS, MediaPipe native CPU inference latency, thermal throttling, and real-hand preview alignment require owner verification on Android hardware.
- **Log-evidence caveat:** the historical test totals above (51/51, 299/299) have no retained run log in the
  repository. They are prior claims, not results re-verified in this session. No new total is claimed here.

---

## 5. Translation correctness interacts with the frame pipeline (2026-11-28)

The scheduler optimisations above are retained — the camera preview stays independently responsive — but
continuous sign recognition needs **ordered temporal context**, so the following are documented constraints,
not things to "optimise away":

| Area | Finding | Evidence |
|---|---|---|
| Temporal buffer | Live path buffers 240 frames with left-zero padding, then resamples to 64. Training used the dataset's own ≤64-frame arrays with no leading pad. No parity fixture covers 240→64. | `gesturemind_controller.dart:313-316,1170`; `temporal_landmark_buffer.dart:130-148`; `continuous_translation_service.dart:1239-1246` |
| Pose features | Live extraction passes `pose: null`, so 21 of 115 feature dimensions are always zero at runtime; training/fixtures include pose. MediaPipe Pose is not wired into GestureMind. | `gesturemind_controller.dart:2100-2105`; `tests/fixtures/isl_continuous_model_parity.json` |
| Frame timing | Canonical velocity features are per-frame, not time-normalised; dt is ignored. Source clips use ~40 ms steps with occasional 2840 ms jumps. | `continuous_model.py:194-214`; `prepare_isl_csltr.py:147-150,186` |
| Handedness tie-break | Python sorts unknown-handedness hands by `(wrist_x, wrist_y, index)`, Dart by `(wristX, index)`. Latent for equal wrist-X. | `landmarks.py:164-166`; `multi_hand_landmarks.dart:182-186` |
| OOD handling | No-sign frames are now rejected at the service boundary; unsupported signing with visible hands is still forced to a memorised sentence. | `continuous_translation_service.dart:translateSequence`; `docs/ISL_TRANSLATION_EVALUATION.md` |

**Do not increase dropped-frame aggressiveness at the cost of temporal evidence.** The 240-frame buffer,
timestamp monotonicity and stale-result rejection are required for meaning-preserving continuous recognition.

## 6. Safety changes affecting measured latency

- Transcript/TTS gating and the no-sign guard add no model inference: the guard reads two already-extracted
  presence flags. No new per-frame allocation and no new isolate round-trip.
- No device latency numbers are claimed. Host benchmark figures in §3 predate these changes and were not
  re-measured in this session.


## 7. Experimental cloud path (2026-11-29)

The optional OpenAI path adds downsampled (384 px) PNG capture at ≤220 ms intervals with a bounded 8-frame
window. Encoding uses `decodeImageFromPixelsSync` off the landmarker's critical path; cloud interpretation
runs asynchronously and never blocks camera rendering. No cloud latency, throughput or memory numbers are
claimed — no real API request has been made. Local scheduler/benchmark figures in §3 predate this path and
were not re-measured. See `GESTUREMIND_OPENAI_ARCHITECTURE.md`.
