# ARGISL execution ledger

Updated 2026-11-30. The requested `/run/media/irfan/0ADF-7DAE/neurosense-x` was initially unmounted, then recovered after mounting UUID `0ADF-7DAE`. It was clean on branch `main` at commit `20a371b` during the initial repository audit; the volume had about 24 GiB free. A separate `/storage/neurosense-build` snapshot was used for Flutter staging and its patch passed `git apply --check` against the recovered repository. The stages and test outcomes below distinguish real project data from software fixtures.

## Work performed

- Researched the original preprint, journal abstract, official ARGISL dataset/access portal and open implementation; surveyed continuous corpora. See `ARGISL_RESEARCH_REVIEW.md` and `ARGISL_DATASET_ACCESS.md`.
- Audited accessible hardware, storage, Python environments, the snapshot, repository training scripts, continuous processed data, model reports and backend integration. Full Research Lab/settings and device behavior remain unverified. No official FDMSE archive or checkpoint was identified in project dataset/model directories.
- Inspected snapshot GestureMind camera/controller, continuous model, online client, local video service, model reports and tests. Found that online camera processing in `openVocab` ignored `cloudConsent`; video could also send frames without checking it. Found a CTC-label-to-English fallback and that unconfirmed finalized subtitles were marked speakable.
- Prepared Flutter fixes for offline default, live and video consent gating/revocation, selected-engine boundaries, removing CTC-as-English fallback, confirmation/idempotent speech handling, ordered online frames, and correct JPEG metadata for recorded-video frames. No model, dataset or existing asset was overwritten.
- Prepared a standalone explicit-CSV dataset validator and generic, mask-preserving temporal utilities. Their format is not verified against official metadata and they are not a training implementation or official HWGATE preprocessor.
- The repository's original continuous preparation code substituted take suffixes for signer IDs and English words for ISL glosses. Its 684 existing records lack verified identity/recording/gloss provenance; 656 gloss strings match the English after basic normalization. Prepared a training gate requiring explicit source provenance, protecting existing outputs from overwrite, and blocking unaudited auxiliary cross-dataset signers. No existing models or data were changed.
- Prepared Research Lab corrections: historical metrics are labeled as take-split results, the English vocabulary is not called a sign-class count, and diagnostics no longer label BLEU as macro F1. Evaluation now withholds gloss WER without declared verified gloss references and returns an unavailable rate when there are no number or negation cases. Replaying 90 saved v6 predictions gave BLEU-4 0.73650 and chrF 0.75055 against stored English, without fresh model inference or signer-independent validation.
- Python preparation tests: 7 passed; signer/gloss provenance tests: 5 passed; evaluation provenance tests: 2 passed; existing continuous-pipeline regression tests: 10 passed. Flutter guardrail, controller, online-client and video test run: 31 passed against the snapshot; the focused Live ISL conversation widget test, 6 Research Lab tests and 11 continuous translation/parity tests also passed. These include mock/software tests, not device or accuracy validation. A broader widget run passed its first widget test but stalled on the next camera/model test for over two minutes and was interrupted; its full suite did not pass. An initial Flutter run hit a SQLite native-asset download attempt and was cancelled; the staged test harness was configured to use the host SQLite library and subsequent runs succeeded. That staging-only `pubspec.yaml` hook was not applied to the original project.
- The existing mocked online-provider tests passed 9 cases; the in-process HTTP endpoint tests passed 5 cases outside the sandbox after timing out inside it. No paid provider call was made. The applied Flutter source files matched the tested snapshot by SHA-256.
- The existing mocked OpenAI backend tests passed 13 cases outside the sandbox, and the OpenAI setup tests passed 5 cases. No real provider request or credential was used in these tests. Code and documentation were committed separately as `d247516` and `202e0ef`; inspect `git log` for subsequent ledger updates.
- `gesturemind_snapshot.patch` contains only nine staged Flutter source/test changes; `snapshot_file_hashes.json` records the baseline and staged SHA-256 hashes. `git apply --check` passed against a clean copy of the build snapshot, not against the missing authoritative checkout. The separate staged docs and `ml` files are not part of that patch.

## Phase status

| Phases | Status |
| --- | --- |
| 0–3 recovery, research, access, resources | Repository recovered and partial audit complete; official dataset application and compressed/extracted size verification pending. |
| 4–8 preparation, validation, features and augmentation | Generic validator and masked temporal utilities staged and software-tested. Official ingestion, extraction, mapping, augmentation and parity remain pending authorized data and repository inspection. |
| 9–12 HWGATE, training, evaluation and student | Not performed; no verified checkpoint or authorized dataset. No accuracy, model size or training time measured. |
| 13–18 continuous research, training and export | Research reviewed. No new continuous training, translation model, benchmark, mobile export or parity measurement. |
| 19–24 application integration and error handling | Guardrails tested against matching build snapshot; physical camera/device validation remains pending. |
| 25–30 benchmark, Research Lab, regression, protection, documentation and gate | Independent 50-sample benchmark and physical-device tests pending. Twelve requested documents prepared. No APK build, cloud training or dataset download. Quality gate not passed. |

## Resume from this checkpoint

1. Preserve branch `main`, existing checkpoints, datasets and unrelated history. Verify the current working tree and file hashes before applying staged changes; do not apply the staging-only SQLite hook.
2. Verify the application and Python changes against the real repository, run the relevant tests, and commit only isolated changes if appropriate.
3. Have the owner submit the official research-access application with their own institutional details and permissions. Ask the dataset team for frontal-only sizes, licensed keypoints, official splits, checkpoints and derived-model distribution rights.
4. Obtain separate authorization before substantial downloads, full/paid training, APK build or physical-device tests. Continue available independent work, and preserve all existing checkpoints.
