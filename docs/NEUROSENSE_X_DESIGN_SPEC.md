# NeuroSense X — Premium UI/UX Design Specification

**Version:** 1.0
**Date:** 2026-11-26
**Status:** Documentation only — awaiting implementation approval
**Scope:** Flutter application UI/UX; no model training, dataset work, backend work, or dependency changes in this phase.

This document replaces the provisional design note with the authoritative
specification. It is based on the audit in `docs/UI_UX_AUDIT.md` and on the real
project state at commit `9d1600c`.

---

## 0. Ground truth used by this specification

### Real artefacts in the repository

| Artefact | Reality |
|---|---|
| GestureMind model | `models/manifests/hagridv2-singlehand-mlp-v1.json` — 11 generic single-hand classes, 42 landmark features, held-out accuracy **0.939012**, macro-F1 **0.939902** |
| BioSense model | `models/manifests/biosense-esc50-mlp-v1.json` — 10 ESC-50 animal sound classes, 26 MFCC features, held-out accuracy **0.433735**, macro-F1 **0.430034** |
| Reports | `research/evaluation/hagridv2-singlehand-mlp-v1.json`, `research/evaluation/biosense-esc50-mlp-v1.json` |
| MediaPipe asset | `hand_landmarker.task`, SHA-256 `fbc2a300…cde1`, bundled at build time |
| APK | Release APK built and verified; contains both manifests and the MediaPipe model |
| Working code | GestureMind camera→landmarks→Dart MLP; BioSense record→MFCC→Dart MLP; Settings persistence |
| Non-working code | SharedContext (no STT/TTS flow), MindPicture (no vision model), SafePath (no detection), VisualMemory (no storage), Research Lab (no data display) |

These facts MUST drive all UI copy. No screen may say "no model loaded" or
"no experiment has been run" while these artefacts exist.

### Constraints

- Disk at time of writing: **30 MB free**. Documentation only; no builds or
  downloads in this phase. Future builds require approved cache cleanup.
- Preserve Flutter + Riverpod + GoRouter + MediaPipe + the shared JSON format.
- Do not remove existing dependencies/files without explicit approval. Remove
  unused *imports/code* only as part of an approved implementation milestone.
- No new heavy dependencies; no fake predictions, metrics or capabilities.

---

## 1. Visual identity

### 1.1 Direction
Premium dark **midnight** research-product aesthetic: calm, precise, spacious,
and accessible. Blue/green hues are used for status, real data and one primary
action — never as decoration. No generic Flutter demo look, no 7-tile grid, no
neon glow, no emoji-as-icon, no unreadable tiny labels.

### 1.2 Colour tokens (dark; light mirror in parentheses)

| Token | Dark | Light | Use |
|---|---|---|---|
| `background` | `#080D18` | `#F5F8FC` | Page ground |
| `surface` | `#0F1626` | `#FFFFFF` | Panels |
| `raised` | `#18233A` | `#EEF3FA` | Nested elements |
| `ink` | `#F2F7FF` | `#0B1626` | Primary text |
| `muted` | `#9FB0C9` | `#4A5A72` | Secondary text |
| `faint` | `#6D809E` | `#65758D` | Meta text |
| `accent` | `#22D3EE` (cyan) | `#0891B2` | Primary action, key state |
| `accentAlt` | `#2DD4BF` (teal) | `#0F766E` | Positive/status, real data |
| `info` | `#3B82F6` | `#2563EB` | Informational |
| `positive` | `#34D399` | `#059669` | Success |
| `warning` | `#FBBF24` | `#B45309` | Caution |
| `negative` | `#F87171` | `#DC2626` | Error |
| `divider` | `#1D2940` | `#E2E8F0` | Hairline only where meaningful |

Contrast: body text ≥ 4.5:1, large text ≥ 3:1, focus ring ≥ 3:1. High-contrast
variant uses pure black/white and removes translucency.

Gradients: **one** subtle radial/linear gradient is allowed in the dashboard
assistance hero only (deep navy → `#0E2A3A`), never on buttons, cards or text.
Shadows only on genuinely floating sheets/dialogs. Glass effects only on a
single status overlay with solid fallback; never over body text.

### 1.3 Typography
- One family: system UI / Inter-equivalent, no network font download.
- Scale: 12 / 14 / 16 / 20 / 24 / 32 / 40 px, scaled by the user's text setting.
- Weights: 400 body, 500 labels, 600 section titles, 700 page title.
- Tabular figures for all metrics, confidences and timestamps.
- Sentence case; no tracked uppercase; no monospace outside code/IDs.

### 1.4 Spacing, radius, elevation
- Spacing scale: 4, 8, 12, 16, 24, 32, 48. One gutter per screen (16 mobile, 24 tablet/desktop).
- Radii: 12 controls, 16 cards, 24 sheets/hero.
- Elevation: lightness steps; no card shadows at rest.
- Touch targets: minimum 48×48; primary buttons ≥ 52 high.

### 1.5 Iconography
Use Material Symbols outline set; one stroke weight. Module icons:
Dashboard `grid_view`, GestureMind `back_hand`, MindPicture `visibility`,
SharedContext `forum`, SafePath `explore`, VisualMemory `psychology`,
BioSense `graphic_eq`, Research Lab `science`, Settings `settings`.
No emoji.

---

## 2. Application shell and navigation

### 2.1 Architecture
- A single `ShellRoute` in `app_router.dart` owns `AppShell`.
- Screens return **body content only** (no nested `Scaffold`/`AppShell`).
- Routes: `/`, `/gesturemind`, `/mindpicture`, `/sharedcontext`, `/safepath`,
  `/visualmemory`, `/biosense`, `/research-lab`, `/settings`.
- Unknown routes use the same shell with a branded error state.

### 2.2 Correct selection for every module

| Route | Bottom bar selection | Secondary destination |
|---|---|---|
| `/` | Dashboard | — |
| `/gesturemind` | GestureMind | — |
| `/mindpicture` | MindPicture | — |
| `/sharedcontext` | SharedContext | — |
| `/safepath` | **More** (sheet open not required; selection = More) | SafePath |
| `/visualmemory` | More | VisualMemory |
| `/biosense` | More | BioSense |
| `/research-lab` | More | Research Lab |
| `/settings` | More | Settings |

The current bug (secondary routes highlighting Dashboard) is prohibited.

### 2.3 Responsive layouts
- **Mobile (<600dp):** bottom bar with Dashboard, GestureMind, MindPicture,
  SharedContext, More. "More" opens a sheet listing all nine routes with the
  current route marked.
- **Tablet (600–1000dp):** compact labelled rail (72dp) + content; no top bar unless needed.
- **Desktop (≥1000dp):** 220dp labelled rail with product mark, grouped
  "Assist" (GestureMind, MindPicture, SharedContext, SafePath) and "Explore"
  (VisualMemory, BioSense, Research Lab), utilities at the bottom (Settings).

### 2.4 Page transitions
Subtle 180 ms fade+8px rise, disabled under reduced-motion setting.

---

## 3. Dashboard

**Question answered:** "What can I do right now?"

Layout order:
1. Header: NeuroSense X mark, greeting, optional display name, settings icon.
2. **Assistance hero** (one gradient): "Start Assistance" primary button opens a
   sheet with GestureMind / SharedContext / MindPicture (only real paths enabled).
3. **Live status strip** — data-driven from bundled manifests and settings:
   - GestureMind: `hagridv2-singlehand-mlp-v1`, 11 classes, test acc 93.90%.
   - BioSense: `biosense-esc50-mlp-v1`, 10 classes, test acc 43.37%.
   - Offline ready; accessibility state; version.
4. **Three quick actions** — GestureMind, SharedContext, MindPicture, each with
   one truthful line (e.g. "11 generic gestures — not ISL").
5. **Recent activity** — from local storage; empty state: "Nothing saved yet".
6. **Secondary list** — SafePath (under development), VisualMemory, BioSense,
   Research Lab, Settings.
7. One short safety line; full disclaimer in Settings → About/Safety.

No tile grid. One-handed reach: primary action in lower half on phone.

---

## 4. Module screen specifications

Each entry lists: layout, primary action, flow, and the four states
(loading / empty / error / success). "Implemented" means code exists today;
"planned" means it must be shown honestly as not available.

### 4.1 GestureMind — implemented (needs repair/polish)
- **Layout:** camera preview fills available area; solid status bar above;
  result panel below with label, confidence meter, Speak, Clear; overlay for 21 landmarks.
- **Primary action:** Start/Stop camera; secondary: switch camera, threshold, Speak, Clear.
- **Flow:** permission → camera → MediaPipe live stream → 42 features → Dart MLP →
  confidence threshold → result → optional TTS.
- **Loading:** "Loading hand model…" while manifest/model initialise.
- **Empty:** "No hand detected — show one hand to the camera."
- **Error:** permission denied (with Open Settings), camera unavailable, detector failure (Retry).
- **Success:** label + confidence; "Unknown" below threshold; two-hand rejection notice.
- **Honesty:** 11 generic gestures; not ISL, not continuous signing.

### 4.2 SharedContext — planned (implement in this redesign)
- **Layout:** conversation thread; transcript composer; channel chips (speech/text).
- **Primary action:** Start listening / Speak message.
- **Flow:** STT → editable transcript → Confirm/Correct → bubble → TTS; text input fallback.
- **Loading:** "Listening…" with waveform animation.
- **Empty:** "No messages yet. Start by speaking or typing."
- **Error:** microphone denied, recognition failed, TTS unavailable — each with retry.
- **Success:** confirmed message bubble with timestamp and channel.
- **Honesty:** gesture reply is not integrated; state it explicitly. Never rewrite text silently.

### 4.3 MindPicture — planned (honest placeholder)
- **Layout:** capture frame, result area, capability list.
- **Primary action:** "Capture image" disabled with explanation until a real model exists.
- **States:** empty ("No image captured"); error (camera denied); success (only with real model).
- **Honesty:** label Implemented / Experimental / Future; no invented detections.

### 4.4 SafePath — planned (honest placeholder)
- **Layout:** explanatory hero, limits list, "Under development" badge.
- **Primary action:** none that implies live detection; "How it will work" sheet only.
- **States:** empty state explains no live analysis is active; no fake markers.
- **Honesty:** does not replace cane/guide dog; no guaranteed safety.

### 4.5 VisualMemory — planned (implement local storage)
- **Layout:** observation list, search field, add sheet, detail row.
- **Primary action:** Add observation (name, relative position, confidence).
- **Flow:** save locally → list → search → delete/clear.
- **States:** loading (empty list skeleton), empty ("No observations saved"), error (storage failure), success (list with "may be outdated" tag).
- **Honesty:** no fabricated observations; locations always marked potentially stale.

### 4.6 BioSense — implemented (polish)
- **Layout:** record control, confidence meter, possible-class result, experimental badge, licence note.
- **Primary action:** Start recording / Stop & analyse.
- **States:** loading (analysing), empty (ready), error (mic denied/analysis error), success (class + confidence).
- **Honesty:** possible sound class only; not behaviour, emotion or translation; CC BY-NC.

### 4.7 Research Lab — planned (data-driven)
- **Layout:** two model cards, metrics table, per-class table, confusion matrix,
  experiment history with config paths.
- **Primary action:** View report (opens the committed JSON via share/sheet).
- **States:** loading (read assets), empty (missing report → honest error), error (parse failure), success (real numbers).
- **Honesty:** every figure comes from `research/evaluation/*.json`; no invented metrics.

---

## 5. Accessibility requirements

- Every icon-only control has `Semantics(label: …)` and a tooltip.
- Live regions announce: permission result, no hand, low confidence, prediction, errors.
- Minimum 48×48 touch targets; primary buttons ≥52 high.
- Text scale range 0.8–2.0×; layout must not overflow at 2.0×.
- High contrast: 4.5:1 body, 3:1 large text/UI; no translucent text.
- Voice feedback: optional shared TTS service using the Settings speech-rate value.
- Haptics: light impact on confirm/result; disabled by setting.
- Keyboard/desktop: focus traversal, Enter/Space activation, visible focus ring.
- Status never colour-only: icon + text + label.
- Reduced motion: disable animations and transitions.

---

## 6. Design system components

`AppShell`, `AppScaffold`, `AppHeader`, `PrimaryAction`, `SecondaryAction`,
`IconAction`, `StatusPill`, `MetricText`, `AppCard`, `SectionHeader`, `StateView`,
`AppSheet`, `ConfirmDialog`, `AccessibleSlider`, `AccessibleToggle`,
`ConfidenceMeter`, `ConversationBubble`, `ModelInfoRow`, `LandmarkPainter`,
`EmptyState`, `ErrorState`, `LoadingState`, `PermissionState`.

Each component has explicitloading/empty/error/disabled/focus states and
semantics labels.

---

## 7. Screen-by-screen implementation plan and acceptance criteria

| # | Milestone | Actions | Acceptance criteria |
|---|---|---|---|
| 1 | Tokens & components | Create colour/typography/spacing tokens; build shared widgets; remove unused imports | `flutter analyze` 0 errors/warnings; component preview widget test passes; no Dart screen changed in this step |
| 2 | Shell & dashboard | Router-level `ShellRoute`; responsive nav; dashboard with real model status | Navigation tests cover all 9 routes; no secondary route highlights Dashboard; dashboard contains no hardcoded "no model" string; widget test asserts real accuracy strings |
| 3 | GestureMind repair | Generation guard, lifecycle pause, throttled UI, shared overlay transform, settings-driven TTS | Controller tests for stale-result rejection and lifecycle; 11-class label from manifest; no fake prediction; `flutter test` green |
| 4 | SharedContext | STT service, editable transcript, message list, TTS, local history | Widget tests for listening/empty/error/success; no silent text rewriting; permission handling verified by fake injection |
| 5 | MindPicture & SafePath | Honest placeholder states, capability labels | No enabled capture/detection button; copy audit test checks "under development"; no fake detections |
| 6 | VisualMemory | Local repository, add/search/delete, stale markers | CRUD tests pass; empty state test; no fabricated entries |
| 7 | Research Lab | Read committed reports, model cards, per-class table, confusion matrix | Test asserts displayed accuracy equals JSON value; no hardcoded metrics |
| 8 | Accessibility & final QA | Semantics, haptics, voice, high contrast, keyboard, reduced motion; full regression | Accessibility widget tests; `flutter test` all green; engine tests unchanged; APK only built after approved disk cleanup |

---

## 8. Out of scope
- Model training, dataset acquisition, backend integration, desktop camera support,
  Play Store signing, large dependency installs.

## 9. Approval gate
Implementation begins only after this document is approved. No Dart files,
dependencies, or files have been modified in this phase.
