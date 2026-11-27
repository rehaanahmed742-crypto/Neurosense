# Demo video review and UI-experience fixes

**Video reviewed:** `/storage/Downloads/WhatsApp Video 2026-11-27 at 5.45.09 AM.mp4`
(96 s, 720×1608). Frames sampled every 8 s. No physical-device interaction by the assistant.

## Issues identified from the video

| # | Observation | Evidence | Root cause / status | Fix |
|---|---|---|---|---|
| 1 | Research Lab cards appeared **white** on a dark page | Frames 11–12 | Likely a stale APK in the browser cache OR un-themed ExpansionTile surfaces. Theme test confirmed `CardTheme.color == #0F1626`. | Added explicit `ExpansionTileThemeData` with dark surface; rebuild APK required. |
| 2 | Body text looked **serif** | Frames 1, 3, 5, 11 | `TextStyle` had no explicit font family; device fallback was not guaranteed. | `AppTypography` now sets `fontFamily: 'Roboto'` explicitly. |
| 3 | Quick-action cards were tall and mostly empty | Frame 3 | `childAspectRatio 2.4` with only an icon and two text lines. | Ratio changed to 1.7, tinted accent circle, arrow, denser layout. |
| 4 | Status pills had muddy translucent backgrounds | Frame 5 | Alpha blend over dark surface. | StatusPill now uses the solid surface token with the tone on icon/text. |
| 5 | UI did not carry the signed "orb + floating mic" visual language of the references | All frames | Dashboard used a plain card hero; bottom bar had no central voice action. | Added drawn `OrbHero` and a floating central microphone action in the mobile shell. |
| 6 | Video shows an older navigation state in places | Frames 1, 7 | Browser may have cached an earlier APK; the current source has the new shell. | Rebuild and reinstall with cache-busting URL. |

## Reference UI adaptation (honest, no fake features)

The supplied images show several products. Only patterns that map to real
NeuroSense X capabilities were adopted:

- **Orb hero + greeting** → dashboard assistance entry (real actions only).
- **Floating central microphone** → SharedContext voice conversation (real STT/TTS).
- **Full-screen camera + large overlay** → GestureMind (existing MediaPipe overlay).
- **Performance dashboard** → Research Lab, using real committed metrics only.
- **Gesture practice/countdown** → not implemented as a fake feature; gesture
  feedback remains live and confidence-aware.

No voice-changer, fake translations, invented detections or fabricated metrics
were added.

## Verification after fixes
See the milestone report in the session log: `flutter test`, `flutter analyze`,
engine tests and a fresh debug APK build. Physical-device confirmation is still
required from the user.
