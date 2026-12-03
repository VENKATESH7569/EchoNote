from __future__ import annotations

import re
import tempfile
from pathlib import Path
from typing import Callable

import numpy as np
from PySide6.QtCore import QEventLoop, QThread, QUrl
from PySide6.QtMultimedia import QAudioDecoder, QAudioFormat

from .audio_capture import read_wav_16k_mono
from .security import validate_public_media_url

MEDIA_FILE_FILTER = (
    "Video & Audio Files (*.mp4 *.mkv *.webm *.mov *.avi *.m4v *.wav *.mp3 *.m4a *.ogg *.flac)"
)


def is_media_url(source: str) -> bool:
    raw = (source or "").strip()
    return raw.lower().startswith("https://") or raw.lower().startswith("http://")


class _AudioDecodeThread(QThread):
    """Decodes local video/audio files to 16 kHz mono float32 PCM using Qt6 bundled FFmpeg."""

    def __init__(self, file_path: str) -> None:
        super().__init__()
        self._file_path = file_path
        self.samples = np.zeros(0, dtype=np.float32)
        self.error_msg = ""

    def run(self) -> None:  # noqa: D401
        fmt = QAudioFormat()
        fmt.setSampleRate(16000)
        fmt.setChannelCount(1)
        fmt.setSampleFormat(QAudioFormat.SampleFormat.Int16)

        decoder = QAudioDecoder()
        decoder.setAudioFormat(fmt)
        decoder.setSource(QUrl.fromLocalFile(str(Path(self._file_path).resolve())))

        chunks: list[bytes] = []
        loop = QEventLoop()

        def on_buffer() -> None:
            buf = decoder.read()
            if buf.isValid():
                chunks.append(bytes(buf.data()))

        def on_error(_err) -> None:
            self.error_msg = decoder.errorString() or "Unable to decode media audio track."
            loop.quit()

        decoder.bufferReady.connect(on_buffer)
        decoder.finished.connect(loop.quit)
        decoder.error.connect(on_error)
        decoder.start()
        loop.exec()

        raw = b"".join(chunks)
        if raw:
            self.samples = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0


def extract_audio_from_media(
    file_path: str,
    on_progress: Callable[[float, str], None] | None = None,
) -> tuple[np.ndarray, str]:
    """Extracts 16 kHz mono PCM from local video/audio files without external FFmpeg binaries."""
    p = Path(file_path)
    if not p.exists():
        raise FileNotFoundError(f"Media file not found: {file_path}")

    title_hint = re.sub(r"[_-]+", " ", p.stem).strip()
    if p.suffix.lower() == ".wav":
        if on_progress:
            on_progress(0.15, "Reading .WAV audio...")
        return read_wav_16k_mono(str(p)), title_hint

    if on_progress:
        on_progress(0.10, f"Extracting audio track from {p.name}...")
    worker = _AudioDecodeThread(str(p))
    worker.start()
    worker.wait()

    if worker.error_msg and len(worker.samples) == 0:
        raise RuntimeError(f"Audio extraction failed for {p.name}: {worker.error_msg}")
    if len(worker.samples) < 3200:
        raise RuntimeError(f"No usable speech/audio track found in {p.name}.")

    if on_progress:
        on_progress(0.30, f"Extracted {len(worker.samples) / 16000.0:.0f}s of audio from {p.name}.")
    return worker.samples, title_hint


def download_video_url_audio(
    url: str,
    on_progress: Callable[[float, str], None] | None = None,
) -> tuple[Path, str]:
    """Downloads best audio stream from YouTube or web video URLs using yt-dlp."""
    safe_url = validate_public_media_url(url)
    try:
        import yt_dlp
    except ImportError as exc:
        raise RuntimeError("yt-dlp is not installed. Run pip install yt-dlp to enable URL import.") from exc

    tmp_dir = Path(tempfile.mkdtemp(prefix="echonote_yt_"))
    out_tpl = str(tmp_dir / "%(id)s.%(ext)s")

    def hook(d: dict) -> None:
        if d.get("status") == "downloading" and on_progress:
            tot = d.get("total_bytes") or d.get("total_bytes_estimate") or 0
            dl = d.get("downloaded_bytes") or 0
            frac = (dl / tot) if tot else 0.3
            on_progress(0.05 + min(1.0, frac) * 0.25, f"Downloading YouTube/video audio ({int(frac * 100)}%)...")

    opts = {
        "format": "bestaudio/best",
        "outtmpl": out_tpl,
        "noplaylist": True,
        "restrictfilenames": True,
        "nocheckcertificate": False,
        "quiet": True,
        "no_warnings": True,
        "progress_hooks": [hook],
    }

    with yt_dlp.YoutubeDL(opts) as ydl:
        info = ydl.extract_info(safe_url, download=True)
        title = str(info.get("title") or "Video Notes").strip()
        filename = Path(ydl.prepare_filename(info))
        if not filename.exists():
            cands = list(tmp_dir.glob("*"))
            if not cands:
                raise RuntimeError("Video audio download produced no output file.")
            filename = cands[0]
    return filename, title
