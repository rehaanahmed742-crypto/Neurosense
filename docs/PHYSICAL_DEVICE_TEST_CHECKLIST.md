# Physical-device checklist — deferred

Physical-device testing and the final APK build require project-owner approval. Nothing here has been run on a physical device.

After approval: verify app permissions and lifecycle; two hands, face and upper-body framing; live preview and no-sign states; different signing speeds and pauses; unknown-sign handling; confirm/edit/reject/copy/speech and no duplicate messages; consent on/off, mid-request revocation and offline behavior; authorized video decoding and cancellation; memory/latency/battery; rotation and background/foreground recovery; and rollback to the previous model. Evaluate meaning with authorized real samples and independent ISL references, not by visual plausibility alone.

---

## Previous project report (preserved)

# NeuroSense X — Physical-Device Acceptance Test Checklist

**Status:** Pending owner verification on physical Android hardware (no device attached during automated verification).

---

## 1. Priority P0 — GestureMind Camera Sizing, Alignment & Real-Time Responsiveness
- [ ] **Camera preview width & height (Portrait):** Open GestureMind → tap `Start camera` → verify the live camera preview occupies full available screen width and ~55–70% of usable height without tiny bounding boxes.
- [ ] **No distortion & both hands visible:** Verify the preview is not stretched; in `Contain (Full Hands)` mode (default), verify both hands fit cleanly inside the signing area without side cropping; toggle `Contain` / `Cover` via the top-right preview button.
- [ ] **Full-screen preview mode:** Tap the full-screen icon on the preview → verify full-screen immersive view respects display cutouts/system bars → verify live prediction & `Exit full screen` / Android Back return cleanly.
- [ ] **Front / rear camera switch:** Tap camera switch → verify preview mirrors on front camera, does not mirror on rear camera, and switches cleanly without frozen frames.
- [ ] **UI responsiveness during recognition (Lag check):** Move hands continuously for 30–60 seconds → verify UI controls, scrolling, mode switching, and navigation remain responsive without freezing or growing lag/backlog.
- [ ] **Settings & Live Diagnostics sheet:** Tap the Settings/Tune icon → verify confidence threshold chips, framing guide toggle, auto-TTS toggle, and live pipeline diagnostics (`Dispatched / Dropped`, `inference EMA ms`, `interval ms`) update cleanly.
- [ ] **Landmark overlay alignment:** Enable `Show hand landmarks` in portrait and landscape, front and rear camera → verify 21-point skeletons track finger tips and wrists accurately without double-rotation or double-mirroring.
- [ ] **No-hand clearing & TTS cooldown:** Remove hands from frame → verify prediction clears promptly; hold a static generic gesture → verify TTS obeys `1.5s` cooldown and `no_gesture` is never spoken.
- [ ] **Camera resource release:** Navigate away from GestureMind or background the app → verify camera indicator turns off immediately (no camera leak).

## 2. GestureMind Live ISL Conversation, Video Tab, ISL/ASL & Two-Way Bridge
- [ ] **Live ISL Conversation & Candidate Sync:** Open `Live ISL` → confirm the bundled
  `isl-continuous-translator-v1` is reported as **experimental / closed-set (100 sentences)**, never as
  unrestricted or medical translation. Test `Confirm sentence`, `Finish sentence`, `Edit`, `Repeat`, `Speak`,
  `Stop speech`, `Send to SharedContext`, transcript `Undo`/`Edit`/`Delete`, typed partner reply, and the
  `Video` tab (expected to report that on-device decoding is unavailable — no upload). In `ISL` mode confirm
  the candidate label matches the `Confirm "<label>"` button and clears when hands leave view.

### 2a. P0 translation-safety checks (must all pass before any release)
- [ ] **No-sign rejection:** cover the camera / remove hands for 5 s → subtitle shows
  "Waiting for recognizable signing." (or the no-sign state), **never** a memorised sentence.
- [ ] **Draft is not confirmed:** sign a supported sentence and let it finalize → badge reads
  "Draft — awaiting confirmation"; the **Confirmed Conversation Transcript stays empty** until the signer
  taps `Confirm sentence`.
- [ ] **No automatic speech:** with the auto-TTS toggle ON, finalize a draft → **nothing is spoken**; after
  explicit `Confirm sentence`, speech occurs (if toggle is on).
- [ ] **Rejected/uncertain output:** feed unsupported signing (e.g. an ISL medical-vocabulary lesson) →
  app shows "Unable to translate this signing reliably." / "Uncertain"; no fluent unrelated sentence is
  auto-confirmed or spoken. **Known limitation:** with visible hands this may still show a memorised draft —
  verify it cannot be confirmed/speaking without review and report the exact observed output.
- [ ] **Edit does not fabricate confidence:** edit a subtitle → no displayed `100%` confidence appears.
- [ ] **Speech from history:** `Speak all` reads only confirmed entries, not drafts.
- [ ] **Generic mode (`HaGRIDv2`):** Verify `palm`, `two_up`, `fist`, `ok`, `stop`, `like`, etc. classify upright in portrait.
- [ ] **ISL A–Z / 0–9, Words (INCLUDE-50), and 10K Prototype:** Switch to ISL sub-modes → verify models load without freezing UI, Top-3 candidate chips appear in 10K Prototype mode, and unstable predictions are never auto-spoken.
- [ ] **ISL Composer → Speech & SharedContext:** Confirm sign, append Quick Phrases, `Space`, `Backspace`, `Undo`, `Edit`, `Copy`, `Speak text`, `Stop speech`, and `Send to SharedContext` → verify `Confirmed ISL` provenance in SharedContext.
- [ ] **Two-Way Bridge (`Reply by Voice`) & Reference/Learn tabs:** Capture live captions via mic, verify auto sign guides + fingerspelling fallback, and verify Learn practice progress persists across restart.

## 3. MindPicture, SafePath & BioSense
- [ ] **MindPicture 2.0:** Test live & captured object detection (`EfficientDet-Lite0`), open-vocab matching (`MobileCLIP-S2`), `Teach this item`, `Find my item`, `Read book / text` (ML Kit OCR), light/color readout, and `Save to VisualMemory`.
- [ ] **SafePath 2.0:** Verify MiDaS v2.1 Small disparity heatmap, left/center/right cues, hardware vibration/tone toggles, and explicit non-metric disclaimer.
- [ ] **BioSense 2.0 & Sound Radar:** Test `Live Vision` (person/animal counting + Pose posture), `Audio Scan` (`YAMNet` + `ESC-50` + VAD), `Multimodal` (`8s` audio TTL), `Snapshot`, and `Deaf Sound Radar` visual banner + vibration alerts; verify temp WAV cleanup.

## 4. SharedContext, VisualMemory, Dashboard, Research Lab & Settings
- [ ] **SharedContext & ICE Quick Card:** Test Speech vs Text composer, message edit/delete/copy, `Look up in ISL`, and 1-tap ICE / "I Cannot Speak" full-screen card.
- [ ] **VisualMemory & Dashboard:** Verify saved observations appear in Dashboard `Recent activity`, survive app restart, and show >6h staleness warning.
- [ ] **Research Lab:** Verify all 12 bundled model entries, untruncated metrics, and sanitized `Copy diagnostic JSON` export.
- [ ] **Settings, Background Shake & Volume Hold:** Test Midnight Dark / Light / High Contrast, `0.8×–2.0×` text scaling, 8 TTS locales, `Simple / Care Mode`, `Volume-button hold` Voice Mic trigger, Caregiver SOS dialer/SMS intent, and `ShakeForegroundService` anti-false-trigger behavior (setting phone down should NOT trigger; deliberate 3-reversal shake should trigger).
- [ ] **TalkBack & Accessibility:** Walk every screen with Android TalkBack enabled and `2.0×` text scaling checking focus order, `>= 48dp` touch targets, and zero clipping/overflow.

## 6. Experimental cloud engine (owner verification only, after credential setup)

- [ ] Confirm the active engine pill reads `offline` on first launch and no online indicator is shown.
- [ ] Start the local backend with `bash scripts/start_neurosense_backend.sh`; verify health at the printed URL.
- [ ] In GestureMind settings, select `OpenAI Cloud`, enter the LAN backend address and development token,
      and confirm no request occurs until the consent switch is enabled.
- [ ] With consent ON, verify the persistent "Online · Experimental cloud AI" indicator appears.
- [ ] Sign a short supported phrase; verify the subtitle is labelled as an unverified draft and is not
      auto-confirmed or auto-spoken.
- [ ] Disable consent or press "Stop cloud processing"; verify no further requests and no online indicator.
- [ ] Verify no OpenAI key is visible anywhere in the app or diagnostic exports.
- [ ] Record actual latency and interpretation quality against verified references; do not assume accuracy.
