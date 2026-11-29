# OpenAI ISL Translation Evaluation

**Status:** BLOCKED — no verified benchmark has been run against the API.

## Required benchmark (not yet available)

At least 50 independently annotated, appropriately licensed ISL examples covering individual signs,
dynamic signs, two-handed signs, short sentences, continuous signing, questions, negation, numbers,
unsupported signs and no-sign input; varied signers, speeds, angles, lighting. References must come from
qualified ISL users, not from AI-generated translations.

## What must be measured

Meaning-preserving accuracy, incorrect translation rate, partial correctness, coverage, unsupported-content
generation, human adequacy/fluency, latency, and cost per processed minute — compared across local v6,
OpenAI cloud, and hybrid engines. Rejected inputs are reported separately, never counted as correct.

## Current evidence

Only mocked software tests exist (`tests/integration/test_openai_backend.py`, 10 tests;
`test/unit/cloud_isl_service_test.dart`, 4 tests). They verify protocol, auth, consent, ordering, schema
validation, stale rejection, budget enforcement and error handling — **not** translation quality.
API connectivity has never been demonstrated here because no replacement credential was provided.

The local offline baseline remains the measured engine: `isl-continuous-translator-v6`, 74.44% exact
accuracy on 90 held-out takes of the 100-sentence closed set (see `ISL_TRANSLATION_EVALUATION.md`).
That number must not be attributed to the cloud engine.
