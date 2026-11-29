"""Browser UI for open-vocabulary ISL translation over the local network.

This is NOT the native Flutter app (camera / MediaPipe / TTS cannot run in a
browser). It is a thin web front-end for the same Gemini translation service:
upload an ISL clip, sample keyframes on the server, show drafts and abstentions.
"""

from __future__ import annotations

import asyncio
import base64
import subprocess
import tempfile
from pathlib import Path
from typing import Any

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import HTMLResponse

from app.gemini_integration.service import service as open_vocab_service

router = APIRouter(tags=["web-isl"])

MAX_UPLOAD_BYTES = 100 * 1024 * 1024
MAX_DURATION_SECONDS = 60
WINDOW_FRAMES = 6
OVERLAP_FRAMES = 3  # ~0.5 s at 5 FPS

PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>GestureMind Web — ISL Translation</title>
<style>
 body{font-family:system-ui,sans-serif;max-width:44rem;margin:2rem auto;padding:0 1rem;color:#16202a;line-height:1.5}
 h1{font-size:1.6rem} .card{border:1px solid #d6dde6;border-radius:12px;padding:1rem;margin:1rem 0}
 input,button{font:inherit;padding:.7rem;border-radius:8px} button{background:#0b6efd;color:#fff;border:0;font-weight:700;cursor:pointer}
 .draft{background:#e7f6ec;padding:.75rem;border-radius:8px;margin:.5rem 0}
 .bad{background:#fff0f0;padding:.75rem;border-radius:8px;margin:.5rem 0}
 small{color:#5a6672}
</style></head><body>
<h1>GestureMind Web — ISL → English</h1>
<p>Upload a short ISL video (max 60 s). Keyframes are sampled on this computer
and sent to the configured multimodal model. Results are drafts only.</p>
<div class="card">
 <input type="file" id="file" accept="video/*">
 <button id="go">Translate</button>
 <p id="status" role="status">Ready.</p>
</div>
<div class="card" id="results"></div>
<script>
const $ = id => document.getElementById(id);
$('go').onclick = async () => {
  const f = $('file').files[0];
  if (!f) { $('status').textContent = 'Choose a video first.'; return; }
  $('go').disabled = true;
  $('status').textContent = 'Uploading and sampling keyframes…';
  $('results').innerHTML = '';
  try {
    const r = await fetch('/web/translate', {method:'POST', body:f,
      headers:{'Content-Type': f.type || 'video/mp4'}});
    const data = await r.json();
    if (!r.ok) throw new Error(data.detail || data.message || ('HTTP '+r.status));
    $('status').textContent = data.status_message || 'Done.';
    $('results').innerHTML = (data.segments || []).map(s =>
      `<div class="draft"><strong>${s.start_ms/1000|0}s–${s.end_ms/1000|0}s</strong><br>${s.english}<br><small>${s.glosses.join(' · ')} · confidence ${s.confidence}</small></div>`
    ).join('') || '<div class="bad">No clear ISL signing was recognised.</div>';
  } catch (e) { $('status').textContent = 'Error: ' + e.message; }
  finally { $('go').disabled = false; }
};
</script></body></html>"""


def _extract_keyframes(video: bytes) -> list[tuple[int, bytes]]:
    """Decode 5 FPS JPEG keyframes (max 512 px) with ffmpeg. Blocking: to_thread."""
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        source = root / "input.mp4"
        source.write_bytes(video)
        ffprobe = subprocess.run(
            [
                "ffprobe", "-v", "error", "-show_entries",
                "format=duration", "-of", "default=noprint_wrappers=1:nokey=1",
                str(source),
            ],
            capture_output=True, text=True, timeout=30, check=False,
        )
        duration = 0.0
        try:
            duration = float((ffprobe.stdout or "0").strip())
        except ValueError:
            duration = 0.0
        if duration <= 0:
            raise ValueError("Could not read video duration")
        if duration > MAX_DURATION_SECONDS:
            raise ValueError(
                f"Video is {duration:.0f}s; limit is {MAX_DURATION_SECONDS}s"
            )
        frames_dir = root / "frames"
        frames_dir.mkdir()
        subprocess.run(
            [
                "ffmpeg", "-hide_banner", "-loglevel", "error",
                "-i", str(source),
                "-vf", "fps=5,scale=512:512:force_original_aspect_ratio=decrease",
                "-q:v", "5", str(frames_dir / "f_%04d.jpg"),
            ],
            capture_output=True, timeout=120, check=True,
        )
        frames = sorted(frames_dir.glob("f_*.jpg"))
        if not frames:
            raise ValueError("No frames could be decoded from this video")
        return [(i * 200, path.read_bytes()) for i, path in enumerate(frames)]


@router.get("/web", response_class=HTMLResponse)
def web_page() -> str:
    return PAGE


@router.post("/web/translate")
async def web_translate(request: Request) -> dict[str, Any]:
    # Raw video bytes, not multipart: avoids an extra dependency and is easy
    # to send from the browser with fetch().
    data = await request.body()
    if len(data) > MAX_UPLOAD_BYTES:
        raise HTTPException(status_code=413, detail="video_too_large")
    if not data:
        raise HTTPException(status_code=422, detail="empty_video")
    try:
        frames = await asyncio.to_thread(_extract_keyframes, data)
    except subprocess.CalledProcessError as exc:
        raise HTTPException(status_code=422, detail="video_decode_failed") from exc
    except (ValueError, subprocess.TimeoutExpired) as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc

    segments: list[dict[str, Any]] = []
    previous: list[str] = []
    start = 0
    while start < len(frames):
        end = min(start + WINDOW_FRAMES, len(frames))
        try:
            result = await open_vocab_service.translate(
                [
                    {
                        "data": base64.b64encode(frames[i][1]).decode("ascii"),
                        "mime": "image/jpeg",
                        "timestamp_ms": frames[i][0],
                    }
                    for i in range(start, end)
                ],
                previous,
            )
        except Exception as exc:  # typed provider errors are surfaced as codes
            raise HTTPException(
                status_code=502, detail=f"translation_unavailable: {type(exc).__name__}"
            ) from exc
        if result["accepted"]:
            text = result["english"].strip()
            segments.append(
                {
                    "start_ms": frames[start][0],
                    "end_ms": frames[end - 1][0] + 200,
                    "english": text,
                    "glosses": result["glosses"],
                    "confidence": result["confidence"],
                }
            )
            previous = [text]
        if end >= len(frames):
            break
        start = end - OVERLAP_FRAMES

    return {
        "status": "ok",
        "frames": len(frames),
        "segments": segments,
        "status_message": (
            f"{len(segments)} draft(s) from {len(frames)} keyframes."
            if segments
            else "No clear ISL signing was recognised."
        ),
    }
