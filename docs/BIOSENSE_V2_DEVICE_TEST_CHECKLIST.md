# NeuroSense X — BioSense 2.0 Physical-Device Test Checklist

**Status:** Deferred to owner (no physical Android phone attached via `adb`; automated Flutter tests mock camera, MediaPipe, and microphone channels).

---

## 1. Permissions & Operating Modes
- [ ] **Mode switching:** Switch cleanly between `Audio Scan`, `Live Vision`, `Multimodal`, and `Snapshot`; verify camera/mic indicators update and unused sensors release immediately.
- [ ] **Camera denial & recovery:** Deny camera permission in `Live Vision` → verify `PermissionState` with `Open system settings` renders; grant and tap `Retry`.
- [ ] **Microphone denial & recovery:** Deny microphone permission in `Audio Scan` / `Multimodal` → verify `PermissionState` renders and recovers cleanly.

## 2. Live Vision & Snapshot (Human & Animal Detection + Tracking)
- [ ] **Portrait & landscape alignment:** Point rear camera at 1–3 people in portrait and landscape → verify `BioSenseOverlayPainter` cyan boxes and `Person #1`, `Person #2` labels align accurately with upright preview.
- [ ] **Animal classes:** Point at a dog, cat, or bird → verify teal boxes (`Dog #1`, `Cat #1`), per-category count chips, and total visible entity count.
- [ ] **Screen/photo suppression:** Point at a person displayed inside a `tv` or `laptop` screen → verify screen-contained detection is suppressed when the screen box is detected.
- [ ] **Occlusion, pause & reset:** Briefly block a tracked person (<1.5 s) → confirm track retains ID; pause and resume; stop and restart → confirm IDs reset to `#1` cleanly.
- [ ] **Snapshot capture & cleanup:** Capture a Snapshot, inspect expandable entity card (`Unavailable` posture, motion uncertainty), tap `Clear results` → verify temp image file is deleted.

## 3. Audio Scan, VAD & Multimodal Fusion
- [ ] **Voice Activity Detection:** Record 3 s of human speech in `Audio Scan` → verify `Speech detected` pill and zero speaker identification/counting claims.
- [ ] **Silence handling:** Record 2 s in a quiet room → verify near-silence uncertainty is surfaced instead of forcing an animal class.
- [ ] **Multimodal fusion & expiration:** In `Multimodal`, detect a person visually and run an audio window → verify separate visual/audio confidences, combined summary sentence, and 8 s audio expiry.
- [ ] **Temp WAV deletion:** Background the app mid-recording → verify recording aborts immediately and temp WAV is deleted.

## 4. Accessibility, Persistence & Performance
- [ ] **AppVoice & cooldowns:** Tap `Speak summary` and `Stop`; enable auto-announce and verify cooldown prevents per-frame chatter.
- [ ] **VisualMemory & Dashboard:** Save a BioSense observation with editable note via preview sheet → verify `From BioSense` pill in VisualMemory and entry in Dashboard `Recent activity`.
- [ ] **2.0× Text Scale & TalkBack:** Test BioSense at `2.0×` text scaling with TalkBack enabled; monitor Android CPU/thermal smoothness during 2 minutes of `Live Vision` (~2.5 Hz throttled inference).
