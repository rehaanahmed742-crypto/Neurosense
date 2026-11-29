# Security & Privacy — GestureMind OpenAI Path

- **Key isolation:** `OPENAI_API_KEY` is read only from backend environment; never in Flutter, Android,
  APK assets, source, docs, Git history or logs. Verified by `scripts/scan_secrets.py` (clean).
- **Compromised key:** the previously shared key is not searched for, recovered, printed or referenced.
- **Auth:** all `/v1/cloud/*` stateful endpoints require `X-Neurosense-Token`; absent token ⇒ 401, so
  anonymous users cannot spend credits. No unrestricted OpenAI proxy exists.
- **Consent:** the Flutter service refuses `translate()` without `consent: true`. No frames are sent before
  consent; cloud engine defaults to Offline.
- **Visible indicator:** "Online · Experimental cloud AI" appears whenever cloud processing is active.
- **No retention:** `store: false` on Responses requests; raw frames are not logged or persisted. Provider
  retention limitations are documented by OpenAI and are outside this app's control.
- **No biometrics:** no facial recognition, identity profiles, emotion/health inference, or sensitive
  characteristic inference. Instructions explicitly forbid these.
- **Redaction:** typed error codes are returned; headers, keys and payloads never appear in error bodies.
- **Transport:** local development binds to 127.0.0.1 and uses HTTP; production must use HTTPS.

## Residual risks

A local network observer could see frames sent to the developer's machine. The API key in the 0600 file is
protected by filesystem permissions only. Cloud interpretation accuracy is unvalidated.
