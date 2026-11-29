# Cost & Usage Report

**Status:** All reported test measurements are mocked. Real API access and ISL
translation accuracy have not been demonstrated by those tests.

## Controls and limitations

Defaults include per-session (20) and per-minute (6) request checks, a daily
estimated budget of zero, limits on images and payload size, a 300-token output
limit, session duration, and bounded retries for transient network failures.
A zero daily budget blocks paid dispatches.

The budget is **not a hard billing cap**. The implementation tracks spending
in memory and resets on restart; the check does not reserve funds against
concurrent requests. The image token count before dispatch is estimated, and
timeouts, retries, or responses rejected after provider processing may incur
charges that are not recorded. Returned token usage and configured prices yield
an estimated cost; check actual charges in the provider account and configure
provider-side spending limits where available.

## Price configuration

Set `OPENAI_INPUT_USD_PER_1M` and `OPENAI_OUTPUT_USD_PER_1M` to current verified
prices for the configured model, using https://openai.com/api/pricing/. Zero
means an unknown price, not free use. The backend refuses paid dispatch unless
both input and output prices are finite and greater than zero.

## Mocked measurement

The backend tests use synthetic token counts and configured test prices. They do
not report actual charges or prove the accuracy of the cloud ISL engine.
