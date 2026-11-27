# ASL Citizen Licence, Provenance, and Handling Record

**No legal advice is given here.** This record documents the source, license
terms, and technical handling safeguards for the Step 7b ASL Citizen temporal
pipeline (`scripts/prepare_asl_citizen.py` and
`research/experiments/asl_citizen_temporal.json`).

## Official Source
- **Dataset:** ASL Citizen (Microsoft Research)
- **Archive URL:**
  `https://download.microsoft.com/download/b/8/8/b88c0bae-e6c1-43e1-8726-98cf5af36ca4/ASL_Citizen.zip`
- **Archive License File:** `ASL_Citizen/use.txt` (**Microsoft Research License Terms** / MSRLA)
- **Split Metadata:** `ASL_Citizen/splits/train.csv`, `val.csv`, `test.csv`
  (`Participant ID,Video file,Gloss,ASL-LEX Code`)

## License Terms & Restrictions (`ASL_Citizen/use.txt`)
1. **Non-Commercial / Non-Revenue Research Only:**
   `ASL_Citizen/use.txt` governs the dataset under **Microsoft Research License Terms**
   (MSRLA), restricting use strictly to **non-commercial, non-revenue-generating
   academic and research purposes**. Commercial use, monetization, or
   deployment in a revenue-generating product or service is not permitted.
2. **Strict Zero Redistribution of Videos or Personal Data:**
   Redistribution, republishing, or sharing of raw ASL Citizen video clips,
   participant likenesses, or Personal Data is strictly prohibited. Neither raw
   `.mp4` files nor the `ASL_Citizen.zip` archive may be committed to git,
   uploaded to third-party mirrors, or bundled with releases.
3. **Stream-and-Discard Extraction (Zero Raw Videos Retained):**
   `scripts/prepare_asl_citizen.py` accesses only the curated 36-class
   communication subset via HTTP Range ZIP64 reading (`--stream-zip`) or a
   user-supplied `--local-zip`, writes each clip only to an ephemeral
   temporary file for MediaPipe `HandLandmarker` extraction into
   `isl-bimanual-temporal-30x93-v1` (`30x93 = 2790` floats), and immediately
   unlinks the temporary `.mp4` in a `finally` block so **zero raw `.mp4`
   videos remain on disk**.
4. **Signer-Disjoint Provenance:**
   `Participant ID` from the official CSVs is mapped to `signer_id`, and
   `prepare_asl_citizen.py` enforces strict zero overlap of `Participant ID`
   across `train`, `val`, and `test` splits before writing
   `datasets/processed/asl_citizen_temporal.jsonl` and
   `datasets/documentation/asl_citizen_preparation_stats.json`.

## Scope Limitation
- ASL Citizen is **American Sign Language (ASL)**, **not Indian Sign Language (ISL)**.
- Models and reports derived from `asl_citizen_temporal.json` (`asl-citizen-daily-temporal-v1` /
  `asl-temporal-seq-v1`) represent an ASL everyday/emergency research baseline
  only and must never be presented as ISL recognition or cleared for commercial use.
