# Privacy and consent

NeuroSense X is designed to keep sensitive information on the device.

## What the app stores locally
- Accessibility preferences (theme, contrast, text size, speech rate).
- User-approved gesture history and corrections.
- User-approved visual memory observations.
- Conversation history recorded during a SharedContext session.

All of these are user-controlled and deletable in Settings or through the
backend API's delete endpoints.

## What the app never does
- Never activates the camera or microphone silently.
- Never stores camera or audio recordings without an explicit user action and
  a visible recording indicator.
- Never invents a scene description, distance, gesture, or classification.
- Never sends data to a cloud service unless the user configures one explicitly.

## Permissions
Camera, microphone and vibration are requested only when a feature that needs
them is used. Each request is preceded by a plain-language explanation.

## Backend
The FastAPI backend is optional. `X-User-Id` is a development scoping header,
**not authentication**. Real deployments must add authentication, TLS and a
documented retention policy before handling sensitive data.

## Secrets
API keys and tokens come from environment variables. `.env` is git-ignored;
only `.env.example` is committed.
