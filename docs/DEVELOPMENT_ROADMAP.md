# NeuroSense X — Development Roadmap

**Version:** 0.1.0
**Date:** 2026-11-19
**Rule:** one phase at a time, keep the repo runnable, test before moving on.

---

## Phase status legend
- ⬜ Not started
- 🟨 In progress
- ✅ Complete (with real verification recorded in `DEVELOPMENT_LOG.md`)

---

## Phase 1 — Foundation ✅
Inspect environment, create structure, initialise Git, configure Python/C++/JS,
define coding standards, write architecture docs, add an environment check
script and a CI skeleton.

**Exit criteria:** repo structure present; docs written; `scripts/check_environment.sh`
runs; at least one real test executes and passes.

## Phase 2 — UI 🟨
Design system, dashboard, GoRouter navigation, all nine screens, responsive
mobile/desktop layouts, settings and accessibility controls.

**Blocked for full verification by:** Flutter SDK installation (see constraints).
Dart source can be authored and statically reviewed before the SDK is present.

## Phase 3 — Neural Network Engine ✅ (MLP + parity; training research continues in Phase 4)
MLP in Python, C++ and JavaScript; shared JSON model format; unit tests;
cross-language parity tests.

**Exit criteria:** forward/backward/save/load tests pass in all three languages;
parity test passes from one exported fixture.

## Phase 4 — GestureMind 🟨 (training pipeline built; candidate dataset researched; acquisition awaiting approval)
Landmark extraction pipeline, dataset documentation, baseline MLP training on
properly sourced data, recognition, text + TTS output, confidence and correction.

## Phase 5 — MindPicture ⬜
Camera, object detection, OCR, scene description, voice Q&A, offline models.

## Phase 6 — SharedContext ⬜
STT → text → gesture → TTS conversation loop, history, confirmation, correction.

## Phase 7 — SafePath & VisualMemory ⬜
Obstacle detection with audio/haptic alerts; local observation storage,
retrieval, stale-memory handling.

## Phase 8 — BioSense ⬜
Audio processing, experimental animal sound/behaviour classification, evaluation.

## Phase 9 — Integration ⬜
Connect Flutter ↔ engines ↔ backend, offline operation, permissions, performance.

## Phase 10 — Deployment ⬜
Android APK + AAB, Linux app/AppImage, Windows build where supported, macOS
where permitted; installation docs.

---

## Cross-cutting activities (every phase)
- Write tests and actually run them; never skip a failed test silently.
- Update `docs/DEVELOPMENT_LOG.md` with commands run and observed results.
- Document any dataset, model, API key or device requirement.
- Keep claims honest: no invented data, scores, or capabilities.
