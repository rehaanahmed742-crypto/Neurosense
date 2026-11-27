# Sign-language dataset research (approval received, no download yet)

Goal: replace/extend the 11-class HaGRID gesture model with a real
sign-language recogniser. **No dataset has been downloaded and no model has
been trained.** All facts below are from official project pages.

## Candidate: WLASL (Word-Level American Sign Language)

Source: https://github.com/dxli94/WLASL (verified README).

| Property | Value |
|---|---|
| Classes | WLASL100 / 300 / 1000 / 2000 subsets |
| Samples | ~21,000 video instances (paper figure) |
| Signers | `signer_id` field present — supports signer-independent splits |
| Format | YouTube video URLs + JSON metadata; preprocessed videos available on request |
| Licence | **C-UDA 1.0 — academic/computational use only, no commercial use** |
| Preprocessing | Requires video download (yt-dlp), frame extraction at 25 fps, then I3D or Pose-TGCN models |
| Limitations | Links rot over time; large download; needs temporal model, not our static MLP |

**Assessment:** Real and well-documented, but heavy, non-commercial, and needs
a new model architecture (I3D/Pose-TGCN). Not a drop-in replacement for the
current landmark MLP.

## Other candidates
- **MS-ASL** — 1,000 classes, 222 subjects, ~25,000 videos; licence not clearly
  stated on the official page we read. Needs review.
- **INCLUDE (Indian Sign Language)** — continuous sentences, research use;
  not isolated gestures, much larger scope.

## Recommended path
1. Start with **WLASL100** for a research-only prototype (100 words, ~2,000
   clips). Confirm acceptance of C-UDA non-commercial terms.
2. Extract MediaPipe landmarks per frame, aggregate into fixed vectors, use
   signer-independent splits, train a temporal model (GRU/LSTM) — this is a new
   model family, not the existing MLP.
3. Evaluate honestly before exposing in the app.

## Not done
Download, extraction, training, evaluation or app integration. Awaiting your
confirmation of the specific dataset/subset and licence terms.
