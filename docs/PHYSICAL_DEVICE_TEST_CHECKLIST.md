# NeuroSense X — Physical-Device Acceptance Test Checklist

**Status:** Pending owner verification on physical Android hardware (no device attached during automated verification).

---

## 1. Cold Launch, Theme & Shell Navigation
- [ ] **Cold launch:** App opens in **Midnight Dark** (`#080D18`) on first launch without white splash flash (`LaunchTheme` / `NormalTheme` match).
- [ ] **Theme toggle & persistence:** Switch Dark → Light → Dark in Settings; force-stop and relaunch app; verify selected theme persists across restart.
- [ ] **SafeArea & transitions:** Top titles, cards, and bottom navigation bar clear status bar, cutout/notch, and gesture navigation insets across all 9 destinations without white flashes.
- [ ] **Android Back behavior:** Pressing system Back on any non-Dashboard route returns to Dashboard before exiting.

## 2. Permissions & Background Shake Service
- [ ] **Camera & Microphone permission states:** Before granting, Dashboard displays `Not requested`; after granting/denying, Dashboard updates on resume (`AppLifecycleListener`).
- [ ] **Denied permission flow:** Denying camera/mic renders `PermissionState` with working `Open system settings` action.
- [ ] **Background shake service (Android 14+):** Enable `Background shake to open` in Settings → verify `POST_NOTIFICATIONS` prompt → verify persistent foreground notification appears → test shake both in-app and while backgrounded/locked (verify Android BAL behavior honestly).

## 3. GestureMind (Generic HaGRIDv2 + ISL Dual-Mode)
- [ ] **Camera & MediaPipe startup:** `Start camera` initializes smoothly; switching front/back camera updates preview and releases old session cleanly.
- [ ] **Generic mode (`HaGRIDv2`) upright classification:** Hold an upright open palm and `two_up` in portrait orientation → verify skeleton overlays align with hand joints and correct label (`palm`, `two_up`, `no_gesture`) is predicted (not `fist` or stuck `palm`).
- [ ] **TTS cooldown & negative class:** Verify `no_gesture` is never spoken and repeated same-gesture TTS obeys cooldown.
- [ ] **ISL Live mode honesty:** Switch to `ISL` → verify `ISL Recognition Model Unavailable` is shown honestly (never substitutes HaGRIDv2), while 1–2 hand MediaPipe landmarks still render if camera is running.
- [ ] **ISL Composer → Speech & SharedContext:** Append tokens / space / backspace / undo / copy / speak text / stop speech / `Send to SharedContext` → verify message arrives in SharedContext with `Confirmed ISL` provenance.
- [ ] **ISL Reference & Learn tabs:** Look up `Help` (Dictionary Lookup), look up a name like `Ria` (Fingerspelling fallback), mark a sign practiced in Learn tab, force-stop and relaunch app → verify practiced progress persists.

## 4. MindPicture & VisualMemory
- [ ] **Capture, timeout & bounding boxes:** Point at a real object (`chair`, `bottle`, `person`) in portrait and landscape → verify `Capture and analyse` completes without spinning indefinitely, bounding boxes align accurately with detected objects, and deterministic 2D `sceneSummary()` speaks cleanly without distance claims.
- [ ] **Empty & Retry:** Point at a blank wall → verify `0 detections` + `Clear` / `Try again`; verify saving a detected object to VisualMemory works.
- [ ] **VisualMemory CRUD & restart persistence:** Add, edit (`100%` preserved), search, filter by category, sort, and delete observations; force-stop and relaunch app → verify observations persist.

## 5. SharedContext & BioSense
- [ ] **Text & Speech modes:** Switch to `Text` mode, type using Android soft keyboard, tap `Send`; switch to `Speech` mode, speak a phrase, stop speaking → verify `Listening` resets cleanly on silence auto-stop; edit/delete/copy a message; tap `Look up in ISL` → opens GestureMind Reference with query prefilled.
- [ ] **Conversation persistence:** Force-stop and relaunch app → verify messages persist.
- [ ] **BioSense recording & cleanup:** Record a 2–5s clip, verify timer increments, stops cleanly at `15s` max or manual stop, displays classification + `43.37%` experimental warning, acknowledges uncertainty, and deletes temporary `.wav` file on stop/backgrounding.

## 6. SafePath, Research Lab & Accessibility
- [ ] **SafePath honesty:** Verify SafePath clearly displays planned/experimental status and zero fabricated distance/obstacle alerts.
- [ ] **Research Lab:** Verify all 3 bundled models + unbundled ISL/SafePath entries display accurately, Confusion Matrix labels are untruncated, and `Copy diagnostic JSON` excludes user observations/messages.
- [ ] **Privacy deletion:** Test `Delete saved records` and `Delete local preferences` in Settings.
- [ ] **TalkBack, 2.0× scale & High Contrast:** Enable TalkBack and `2.0×` text scaling in Settings; walk every screen checking focus order, button labels (`>= 48dp` targets), and zero text clipping/overflow.
