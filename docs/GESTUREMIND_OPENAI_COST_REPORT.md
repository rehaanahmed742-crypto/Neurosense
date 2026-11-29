# Cost & Usage Report

**Status:** no real API usage has occurred. All reported numbers are from mocked tests only.

## Controls implemented

Per-session request limit (20), per-minute limit (6), daily hard budget (default 0 = no requests),
max images/request (8), max image bytes (1.5 MB), max payload (12 MB), max output tokens (300),
session duration (900 s), idle prevention (no automatic cloud requests without a full window),
duplicate/stale sequence rejection, and bounded retries (1) only for transient network failures.

`BudgetController.reserve()` runs **before** dispatch; `charge()` uses actual token usage. Concurrent
requests are limited by the per-minute and per-session counters. App-enforced budgets are the only hard
limit — provider budget alerts are not relied upon.

## Price configuration

Prices are **not hardcoded** (unverified pricing must not be invented). Set
`OPENAI_INPUT_USD_PER_1M` and `OPENAI_OUTPUT_USD_PER_1M` from the owner's verified pricing
(https://openai.com/api/pricing/). Zero means "unknown cost", and the system charges zero to accounting
but still refuses to dispatch when the daily budget is 0.

## Mocked measurement

The backend test suite records 1 mocked request with 1200 input / 40 output tokens and reports a non-zero
estimated cost when test prices are configured. No real billing data exists yet.
