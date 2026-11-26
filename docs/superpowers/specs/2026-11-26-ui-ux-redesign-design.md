# NeuroSense X — UI/UX redesign design specification

**Date:** 2026-11-26
**Status:** proposed for approval (Phase 2 gate)
**Input evidence:** `docs/UI_UX_AUDIT.md`, user's reference screenshots, current
source and shipped APK. A reviewer will read this before implementation; if
they find material gaps, you may be asked one round of questions.

## 1. Intent and why

NeuroSense X is an accessibility product, so the interface must be usable by
people with limited vision, limited speech, or motor constraints — often in a
stressful, one-handed situation. The current app is honest but reads as a
college prototype: a grid of near-identical modules, static aspirational copy,
incorrect status claims, and four feature screens that do nothing.

The redesign has two equal goals: **make the product visibly premium and calm**,
and **make the real capabilities reachable in one or two taps**. Accuracy of
claims is a hard constraint, not a nice-to-have.

## 2. Goals, non-goals, anti-goals

**Goals**
- One coherent dark-first design system shared by all nine routes.
- A dashboard that prioritises three actions, not seven tiles.
- Every interactive control does something real; every screen states its true status.
- Full honest state coverage: loading, empty, permission, error, success.
- Screen-reader labels, scalable text, high contrast, haptics and voice feedback.
- Preserve the working engines, models, reports, Riverpod + GoRouter architecture.

**Non-goals**
- New ML models, retraining, or dataset acquisition in this milestone.
- Building a backend/API integration; offline-first stays.
- Desktop camera support claims; Android remains the only verified camera platform.

**Anti-goals (what would make this fail)**
- A beautiful shell hiding non-functional modules.
- Fake detections, fabricated metrics, "coming soon" copy presented as live capability.
- A generic AI-template look: centred hero, row of icon cards, neon gradients.
- Removing accessibility settings or reducing touch targets to "look sleek".

## 3. Constraints and decisions already made

- Flutter/Dart, Riverpod, GoRouter, MediaPipe, existing shared JSON format.
- Disk is critically low (~30 MB free at audit time). No large builds until
  approved cache cleanup; no new heavy dependencies.
- The audit found 11 unused packages; remove them as part of the repair.
- Style drawn with `design-taste-frontend --app --kind workspace --theme dark`:
  **`true-black-flat`**, seed `184732790`. Its move: one ground, elevation by
  lightness step, no borders/shadows at rest, active nav marked by text
  brightness, colour reserved for data/status.
- **Redraws (our calls, stated plainly):**
  1. **Palette:** user direction specifies midnight/deep charcoal, not literal
     `#000`; adopt ground `#0A0F1A`, surface `#111827`, raised `#1B2536`, with
     cyan/teal/electric blue (`#22D3EE`, `#2DD4BF`, `#3B82F6`) as accents.
     Reason: explicit user brand direction overrides the dealt true-black palette.
  2. **Accent use:** style reserves hue for data only; user wants accents in the
     brand. Compromise: accents on the single primary action, status indicators
     and real data; never on navigation chrome or decorative borders.
  3. **Depth:** allow one restrained gradient in the dashboard assistance hero
     and soft shadows only on floating sheets/dialogs; no glows or neon.
     Reason: explicit user request for premium depth, bounded to avoid slop.
  4. **Face/signature element:** the **21-point hand-landmark constellation**
     becomes the recurring motif (dashboard hero, GestureMind overlay, research
     identity). It belongs to this product's actual work, not a generic orb.

## 4. Design system

### 4.1 Tokens
- **Colour roles:** `background`, `surface`, `raised`, `ink`, `muted`, `faint`,
  `accent`, `positive`, `negative`, `warning`, plus dark/light variants.
  High-contrast variant swaps to maximum-contrast ink/surface and removes translucency.
- **Spacing:** 4, 8, 12, 16, 24, 32, 48. One gutter value per screen.
- **Radius:** 12 (controls), 16 (cards), 24 (hero/sheets). Consistent.
- **Type:** one family (system/Inter-equivalent, no download), sizes
  12/14/16/20/24/32/40, weights 400/500/600/700, tabular figures for numbers.
- **Elevation:** lightness steps, not shadows; shadow only for sheets/dialogs.
- **Motion:** 120–220 ms, opacity/transform only; reduced-motion fallback.

### 4.2 Reusable components (create in `lib/shared/widgets/`)
`AppShell` (route-level), `AppScaffold`, `AppHeader`, `PrimaryAction`,
`SecondaryAction`, `IconAction` (with semantics), `StatusPill`, `MetricText`,
`AppCard`, `SectionHeader`, `StateView` (loading/empty/error/permission),
`BottomSheetHost`, `ConfirmDialog`, `AccessibleSlider`, `AccessibleToggle`,
`ConfidenceMeter`, `ConversationBubble`, `ModelInfoRow`, `LandmarkPainter`.

### 4.3 Navigation shell
- Move `AppShell` out of individual screens into a `ShellRoute` in
  `app_router.dart`; screens expose body only.
- Desktop: 210–240 px labelled rail with product mark and grouped
  primary/secondary destinations; active item by label brightness + subtle fill.
- Mobile: bottom bar with the three primary destinations plus a "More" action
  opening a sheet containing all nine routes; correct active state on every route.
- Error route uses the same shell.

## 5. Screen designs

### 5.1 Dashboard — question: "what can I do right now?"
- Branded header: NeuroSense X mark, short time-of-day greeting, optional display name.
- Real status strip derived from bundled manifests and settings: two loaded models,
  offline capability, accessibility state. **Never hardcode "no model loaded".**
- One large primary action: **Start Assistance** → opens a bottom sheet choosing
  GestureMind, SharedContext or MindPicture (only implemented paths are enabled).
- Three quick-action cards: GestureMind, SharedContext, MindPicture — with one-line
  truthful capability statement each.
- "Recent activity" from local storage (empty state honest: "Nothing saved yet").
- Secondary modules in a compact list, not a tile grid: SafePath (under development),
  VisualMemory, BioSense, Research Lab, Settings.
- One short safety line; full disclaimer in Settings → About/Safety.

### 5.2 GestureMind — question: "what gesture did the user just make?"
- Camera-first: preview fills the available area; a translucent-free, solid
  status bar above it shows camera/permission/model state.
- Overlay: real 21-point landmarks with connections, using one shared transform.
- Result panel: large predicted label, confidence meter, explicit "Unknown" when
  below threshold, no-hand and two-hand states, and a Speak button using settings' rate.
- Controls: Start/Stop, camera switch, threshold cycle, Clear. Generation guard
  prevents stale results; lifecycle pauses capture when backgrounded.
- Copy states clearly: 11 generic single-hand gestures, not ISL or continuous signing.

### 5.3 SharedContext — question: "what did the other person say, and what will be spoken?"
- Two-column conversation view on desktop, stacked on phone.
- Speech-to-text via `speech_to_text` with permission/error states; editable
  transcript; explicit Confirm/Correct before speaking; text input fallback.
- Message bubbles with sender, channel (speech/text), confidence where available,
  confirmed marker, timestamps. Gesture reply is **not** integrated in this milestone;
  the UI says so rather than pretending.
- Clear, Speak, Start/Stop listening, and local conversation history.

### 5.4 MindPicture — question: "what was recognised in this image?"
- Honest status: "Not implemented — no object/OCR model bundled".
- Capture/retake/clear controls disabled with explanation; read-aloud and result
  area show an empty state, not fake detections.
- Clearly separated labels: Implemented / Experimental / Future.

### 5.5 SafePath — question: "is supplementary awareness available?"
- Under-development screen with a real explainer sheet and no live detections.
- No fake obstacle markers, no "safe" claim; explicit cane/guide-dog disclaimer.

### 5.6 VisualMemory — question: "what have I saved, and is it still current?"
- Local-first observation list with add/search/delete/clear backed by a repository.
- Each item: name, relative position, timestamp, confidence, "may be outdated" tag.
- Empty state invites the first saved observation; no fabricated memories.

### 5.7 BioSense — question: "what sound class is most likely?"
- Keep the working record → analyse → result flow; refine visually with the shared
  components, confidence meter and explicit "possible sound class, not behaviour/emotion".
- Experimental badge and CC BY-NC licence note.

### 5.8 Research Lab — question: "what did our real experiments show?"
- Data-driven from committed reports and bundled manifests: two model cards with
  input size, classes, accuracy, macro-F1, dataset source and licence.
- Per-class table and confusion matrix from the JSON reports; no invented numbers.
- Experiment history list with real config paths and timestamps.

### 5.9 Settings — accessibility and privacy
- Theme (dark/light), high contrast, text scale up to 2.0×, speech rate applied
  to all TTS, optional haptics, optional voice feedback, reduced motion.
- Privacy panel: exact local data categories, delete actions with confirmation.
- About/Safety: full disclaimer, licences, model provenance, app version.

## 6. States, errors and lifecycle
- Every screen has loading / empty / success / failure / permission-denied states.
- Typed errors via the existing `Result` type; global `FlutterError.onError`.
- Camera/audio controllers implement lifecycle pause/resume and explicit close.
- No silent `catch (_)` without logging or user-visible recovery.

## 7. Accessibility
- Semantic labels/tooltips on every icon control and state chip; live regions for
  predictions and errors; 48+ px touch targets; text scales with settings;
  high-contrast tokens; haptic feedback on meaningful events; never colour-only status.

## 8. Performance and storage
- Throttle GestureMind UI updates to ~5–10 Hz; no per-frame whole-screen rebuilds.
- Keep inference off the main isolate where practical; reuse one loaded model.
- No new heavy dependencies; remove unused ones; no unnecessary builds.

## 9. Testing plan
- Update/extend widget tests for shell navigation, all states, semantics labels.
- Add controller tests with injected fakes for camera/audio/STT/repositories.
- Re-run `flutter analyze`, `flutter test`, engine tests, parity tests.
- Physical-device testing only if ADB device becomes available; otherwise report NOT RUN.

## 10. Implementation order (after approval)
1. Tokens, theme and shared components; remove unused dependencies.
2. Router-level shell + dashboard redesign.
3. GestureMind visual/functional repair.
4. SharedContext implementation.
5. MindPicture/SafePath/VisualMemory honest states + VisualMemory storage.
6. Research Lab data-driven view; Settings completion.
7. Accessibility pass, error handling, tests, documentation, build if disk allows.

## 11. Left to the builder
Exact widget decomposition, file names, animation curves, copy polish, and the
choice of local storage engine for VisualMemory (SQLite vs JSON file) are the
builder's calls, provided the stated behaviour and honesty constraints hold.
