# HaGRIDv2 licence and provenance record

**Reviewed:** 2026-11-19. **No legal advice is given here.**

## Source (verified)
- Official repository: https://github.com/hukenovs/hagrid
- Branch used: `Hagrid_v2-1M` (the README on `master` documents it)
- Annotation archive URL:
  `https://rndml-team-cv.obs.ru-moscow-1.hc.sbercloud.ru/datasets/hagrid_v2/annotations_with_landmarks/annotations.zip`
- Official downloader (`download.py`) supports `--annotations` alone; the image
  corpus was never requested.

## Licence facts (verified from official sources)
- The official README states the work is licensed under a **variant of
  Creative Commons Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)**
  and points to a specific licence PDF at `license/en_us.pdf` in the repository.
- The canonical CC BY-SA 4.0 deed (https://creativecommons.org/licenses/by-sa/4.0/)
  states: sharing and adapting are permitted, including commercially, **subject
  to Attribution, ShareAlike and no additional restrictions**. It also warns
  that the deed is a summary, not the legal code, and that other rights
  (publicity, privacy, moral rights) may limit intended uses.

## Obligations we must honour
1. **Attribution.** Credit the dataset authors and HaGRIDv2, link the licence,
   and indicate changes. The model manifest and experiment report record the
   source URL and the preparation steps.
2. **ShareAlike.** If a modified version of the material is distributed, it
   must be distributed under the same (or a compatible) licence. Whether a
   trained model counts as an adaptation is a legal question — **we do not
   assert an answer**. Any release containing data or derived artifacts needs
   legal review.
3. **Specific variant.** The official repository supplies its own licence PDF;
   it may differ from the canonical deed. That PDF must be reviewed before any
   distribution.
4. **No commercial-use clearance.** We explicitly **do not claim** that
   commercial use of a model trained on this data is cleared. This project is
   currently research-only.
5. **Other rights.** The dataset contains images of people. We avoided the
   images entirely and use only auto-generated landmarks plus pseudonymous
   `user_id` values, which reduces but does not eliminate privacy considerations.

## Integrity record (verified, no cryptographic checksum published)
- No checksum file exists in the official repository root (checked with the
  GitHub contents API), so cryptographic authenticity could not be verified.
- Downloaded size: **719,041,314 bytes**, exactly matching the HTTP
  `Content-Length` reported by the official host.
- ZIP members: **121**; exact uncompressed total: **4,248,754,505 bytes
  (3.96 GiB)**.
- `zipfile.testzip()` over all members: **passed** (CRC check).
- Layout: `annotations/train` (35 files), `annotations/val` (44),
  `annotations/test` (41) plus the root directory entry.
- The archive was **not extracted**. JSON members are streamed directly from
  the ZIP by `neurosense_train.hagrid`, avoiding a 3.96 GiB disk write with
  only 6.7 GB free.

## Scope limitation
These are generic camera gestures, **not Indian Sign Language**. This baseline
must never be presented as ISL recognition or as a production accessibility
capability.
