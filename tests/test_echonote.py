from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import uuid
import wave
from datetime import datetime, timedelta
from pathlib import Path

import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))

from echonote.asr_engine import AsrEngine
from echonote.audio_capture import AudioChunk, read_wav_16k_mono
from echonote.controller import EchoNoteController
from echonote.diarizer import SAMPLE_RATE, SpeakerDiarizer
from echonote.local_llm import LocalLlamaServer
from echonote.model_manager import AsrFamily, ModelManager, ResolvedAsrPaths
from echonote.models import (
    UNCERTAIN_SPEAKER_ID,
    AudioCaptureMode,
    EchoNoteSettings,
    ListenerStatus,
    LlmBackendMode,
    TranscriptSegment,
)
from echonote.storage import MeetingStorage
from echonote.summarizer import SummarizerService


@pytest.fixture(autouse=True)
def isolated_settings(tmp_path, monkeypatch):
    """UI interactions must never write into the developer's installed application."""
    monkeypatch.setattr(EchoNoteSettings, "config_path", staticmethod(lambda: tmp_path / "settings.json"))


def pdf_text(path):
    from PySide6.QtPdf import QPdfDocument
    document = QPdfDocument()
    assert document.load(str(path)) == QPdfDocument.Error.None_
    assert document.pageCount() > 0
    return " ".join(" ".join(document.getAllText(i).text().split()) for i in range(document.pageCount()))


@pytest.mark.parametrize("mode", ["meeting", "video"])
def test_import_live_draft_reads_only_spoken_turns(tmp_path, mode):
    from echonote.guide_adapter import transcript_for_lessons
    from echonote.storage import FILE_FULL

    start = datetime.now()
    turn = TranscriptSegment(start.isoformat(), "system", "Filter the rows first.",
                             speaker_label="Alex", offset_seconds=10)
    store = MeetingStorage()
    store.write_incremental_notes(tmp_path, start, [turn], mode)
    source = (tmp_path / FILE_FULL).read_text(encoding="utf-8")
    _, recovered, _, detected = store.parse_notes_markdown_segments(source, start)
    assert detected == mode
    assert [(s.text, s.offset_seconds) for s in recovered] == [(turn.text, 10)]
    assert transcript_for_lessons(source) == source.splitlines()[-1]


@pytest.mark.parametrize("require_review", [True, False])
def test_auto_invalid_model_keeps_review_policy(monkeypatch, require_review):
    from echonote.learning_guide import GuideError, InvalidModelResponse
    import echonote.summarizer as summarizer

    service = SummarizerService()
    monkeypatch.setattr(service, "fetch_ollama_models", lambda url: ["fixture"])
    monkeypatch.setattr(service._model_manager, "resolve_llama_server", lambda: None)

    def fail_validation(*args):
        raise InvalidModelResponse("Unverified source citations")

    monkeypatch.setattr(summarizer, "reviewed_analysis", fail_validation)
    settings = EchoNoteSettings(llm_backend=LlmBackendMode.AUTO, outputs=["full", "explanation"])
    turns = [TranscriptSegment(datetime.now().isoformat(), "system",
                               "Query folding sends supported filters to the data source.")]
    if require_review:
        with pytest.raises(GuideError, match="Unverified source citations"):
            service.analyze(turns, settings, require_review=True)
    else:
        analysis = service.analyze(turns, settings)
        assert analysis.engine_used and analysis.topic_explanations


@pytest.mark.parametrize("with_mic", [False, True])
def test_recording_follows_new_output_without_restarting_session(monkeypatch, with_mic):
    from unittest.mock import Mock
    from PySide6 import QtMultimedia
    from echonote import audio_capture as audio

    devices = Mock()
    devices.defaultAudioOutput.return_value.id.return_value = b"wired"
    monkeypatch.setattr(QtMultimedia, "QMediaDevices", lambda: devices)
    monkeypatch.setattr(audio, "pyaudio", Mock())
    opened = []

    def start(runner):
        opened.append(runner.source_name)
        runner._stream = Mock()
        runner._stream.is_active.return_value = True
        return True

    monkeypatch.setattr(audio._WasapiStreamRunner, "start", start)
    capture = audio.WindowsAudioCapture(lambda chunk: None)
    assert capture.start(capture_mic=with_mic, capture_system=True)
    expected = ["system", "mic"] if with_mic else ["system"]
    streams = [r._stream for r in capture._runners]
    capture.set_paused(True)
    devices.defaultAudioOutput.return_value.id.return_value = b""
    capture.refresh_output()
    devices.defaultAudioOutput.return_value.id.return_value = b"bluetooth"
    capture.refresh_output()
    capture.refresh_output()
    assert opened == expected * 2
    assert capture.is_running and capture.is_paused
    for stream in streams:
        stream.close.assert_called_once()
    capture.stop()
    capture.refresh_output()
    assert opened == expected * 2


def test_stop_preserves_final_turn_before_model_failure(tmp_path, qapp, monkeypatch):
    from unittest.mock import Mock
    from echonote.storage import FILE_FULL

    ctrl = EchoNoteController(storage=MeetingStorage(), auto_download_missing=False)
    ctrl.settings = EchoNoteSettings(custom_meetings_root=str(tmp_path),
                                    llm_backend=LlmBackendMode.ON_DEVICE_LLM,
                                    enable_speaker_diarization=False, save_audio_backup=False)
    ctrl._begin_active_session()
    folder = ctrl._draft_folder
    final_turn = TranscriptSegment(datetime.now().isoformat(), "system", "The final assignment is due Friday.")
    asr = Mock(is_ready=True)
    asr.process_pcm16_chunk.return_value = [final_turn]
    asr.flush_all.return_value = []
    monkeypatch.setattr(ctrl, "asr", asr)
    # A chunk accepted by the capture callback can still be waiting for ASR at Stop.
    def stop_capture():
        ctrl._chunk_queue.put(AudioChunk(source="system", pcm16=b"\x00\x00", rms=0.1))

    monkeypatch.setattr(ctrl.capture, "stop", stop_capture)
    from threading import Event
    started, release = Event(), Event()

    def slow_analysis(*args, **kwargs):
        started.set()
        assert release.wait(10)
        raise ValueError("model interrupted")

    analyze = Mock(side_effect=slow_analysis)
    monkeypatch.setattr(ctrl.summarizer, "analyze", analyze)
    ctrl.stop_and_save_async()
    assert started.wait(10)
    try:
        saved = (folder / FILE_FULL).read_text(encoding="utf-8")
        assert final_turn.text in saved
        assert analyze.call_args.kwargs["source_markdown"] == saved
        assert analyze.call_args.kwargs["require_review"]
        assert ctrl.status == ListenerStatus.IDLE
        monkeypatch.setattr(ctrl.capture, "start", lambda **kwargs: True)
        ctrl.start_listening()
        second_folder = ctrl._draft_folder
        assert second_folder != folder
        assert ctrl.status == ListenerStatus.LISTENING
    finally:
        release.set()
    ctrl._generation_pool.submit(lambda: None).result(timeout=10)
    assert ctrl._draft_folder == second_folder
    assert ctrl.status == ListenerStatus.LISTENING
    assert "model interrupted" in ctrl.background_message
    monkeypatch.setattr(ctrl.capture, "stop", lambda: None)
    ctrl.shutdown()


@pytest.mark.parametrize("finish,expected", [("stop", '{"lesson":1}'), ("length", None)])
def test_local_model_stream_requires_complete_answer(monkeypatch, finish, expected):
    from unittest.mock import MagicMock

    server = LocalLlamaServer()
    monkeypatch.setattr(server, "_ensure_started", lambda *args: 8080)
    request = MagicMock()
    response = request.return_value.__enter__.return_value
    response.iter_lines.return_value = [
        b'data: {"choices":[{"delta":{"content":"{\\"lesson\\":"}}]}',
        b'data: {"choices":[{"delta":{"content":"1}"}}]}',
        ('data: {"choices":[{"delta":{},"finish_reason":"' + finish + '"}]}').encode(),
        b'data: [DONE]',
    ]
    monkeypatch.setattr("echonote.local_llm.requests.post", request)
    assert server.complete("server", "model", "explain", "source") == expected
    assert request.call_args.kwargs["stream"]


def _find_local_models() -> tuple[str, str, str]:
    """Finds locally cached WeSpeaker, Silero VAD, and Parakeet models if present."""
    candidates = [
        Path(tempfile.gettempdir()) / "echonote_asr_bench_models",
        Path(os.environ.get("LOCALAPPDATA", "")) / "EchoNotePy" / "models",
        Path(os.environ.get("LOCALAPPDATA", "")) / "EchoNote",
    ]
    vad = ""
    spk = ""
    para_dir = ""
    for root in candidates:
        if not root.exists():
            continue
        if not vad and (root / "silero_vad.int8.onnx").exists():
            vad = str(root / "silero_vad.int8.onnx")
        if not spk:
            for fname in ("nemo_en_titanet_large.onnx", "nemo_en_titanet_small.onnx", "wespeaker_en_voxceleb_resnet34_LM.onnx"):
                if (root / fname).exists():
                    spk = str(root / fname)
                    break
        if not para_dir and (root / "parakeet_tdt_06b_v2").exists():
            matches = list((root / "parakeet_tdt_06b_v2").rglob("tokens.txt"))
            if matches:
                para_dir = str(matches[0].parent)
    return spk, vad, para_dir


def _synth_voice_tone(freqs: list[float], duration_s: float = 2.0, amp: float = 0.22) -> np.ndarray:
    """Synthesizes harmonic speech-like multi-formant signal for deterministic offline tests."""
    t = np.linspace(0.0, duration_s, int(SAMPLE_RATE * duration_s), endpoint=False, dtype=np.float32)
    sig = np.zeros_like(t)
    for idx, f in enumerate(freqs):
        sig += (amp / (idx + 1.0)) * np.sin(2.0 * np.pi * f * t)
    # Natural speech amplitude envelope (syllable-like modulation)
    env = 0.55 + 0.45 * np.sin(2.0 * np.pi * 3.8 * t)
    return (sig * env).astype(np.float32)


def _synth_sapi_wav(voice_hint: str, text: str, out_wav: Path) -> bool:
    """Uses Windows SAPI TTS to synthesize natural speech WAV when available."""
    if sys.platform != "win32":
        return False
    ps = (
        "Add-Type -AssemblyName System.Speech; "
        "$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; "
        f"$v = ($s.GetInstalledVoices() | Where-Object {{ $_.VoiceInfo.Name -like '*{voice_hint}*' }} | Select-Object -First 1); "
        "if ($null -eq $v) { exit 2 }; "
        "$s.SelectVoice($v.VoiceInfo.Name); "
        "$s.Rate = 0; "
        f"$s.SetOutputToWaveFile('{str(out_wav).replace(chr(39), chr(39)*2)}'); "
        f"$s.Speak('{text.replace(chr(39), chr(39)*2)}'); "
        "$s.Dispose()"
    )
    proc = subprocess.run(
        ["powershell", "-NoProfile", "-Command", ps],
        capture_output=True,
        text=True,
        timeout=30,
    )
    return proc.returncode == 0 and out_wav.exists() and out_wav.stat().st_size > 1000


def _formant_shift(samples: np.ndarray, ratio: float) -> np.ndarray:
    """Creates a distinct speaker timbre/pitch variant while preserving intelligible words."""
    if len(samples) < 64:
        return samples
    # Resample to change pitch+formants cleanly, then normalize RMS
    n_mid = max(64, int(len(samples) / ratio))
    x_old = np.linspace(0.0, 1.0, len(samples), dtype=np.float32)
    x_mid = np.linspace(0.0, 1.0, n_mid, dtype=np.float32)
    shifted = np.interp(x_mid, x_old, samples).astype(np.float32)
    peak = float(np.max(np.abs(shifted)))
    if peak > 1e-4:
        shifted *= 0.65 / peak
    return shifted


def _write_wav_16k(path: Path, samples: np.ndarray) -> None:
    pcm16 = (np.clip(samples, -1.0, 1.0) * 32767.0).astype(np.int16).tobytes()
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        wf.writeframes(pcm16)


def test_diarizer_single_and_multi_speaker_clustering_and_uncertainty() -> None:
    """Covers single-speaker consistency, 5+ distinct speakers, background noise, and uncertain handling."""
    diarizer = SpeakerDiarizer()

    # 5 acoustically distinct speaker voiceprints (separated harmonic formant bands)
    spks = [
        _synth_voice_tone([115.0, 340.0, 820.0], 2.2),
        _synth_voice_tone([245.0, 740.0, 1850.0], 2.2),
        _synth_voice_tone([420.0, 1300.0, 2900.0], 2.2),
        _synth_voice_tone([680.0, 2100.0, 4100.0], 2.2),
        _synth_voice_tone([980.0, 3150.0, 5600.0], 2.2),
    ]

    # Single-speaker repeated utterances stay Person 1
    a1 = diarizer.identify(spks[0])
    a2 = diarizer.identify(spks[0] * 0.85)
    assert a1.speaker_label == "Person 1"
    assert a2.speaker_id == a1.speaker_id

    # Introduce Speakers 2..5
    assigned_ids = [a1.speaker_id]
    for idx in range(1, 5):
        res = diarizer.identify(spks[idx])
        assigned_ids.append(res.speaker_id)
        assert res.speaker_label == f"Person {idx + 1}"
    assert len(set(assigned_ids)) == 5

    # Re-appearance of Speaker 2 & Speaker 4 maps back consistently
    again2 = diarizer.identify(spks[1] * 0.9)
    again4 = diarizer.identify(spks[3] * 1.1)
    assert again2.speaker_id == assigned_ids[1]
    assert again4.speaker_id == assigned_ids[3]

    # Brief / very low-RMS noisy overlap clip -> must NOT hallucinate a confident new Person 6
    rng = np.random.default_rng(42)
    overlap_noisy = 0.5 * spks[0][: int(0.65 * SAMPLE_RATE)] + 0.5 * spks[2][: int(0.65 * SAMPLE_RATE)]
    overlap_noisy += rng.normal(0.0, 0.04, size=len(overlap_noisy)).astype(np.float32)
    uncertain = diarizer.identify(overlap_noisy * 0.05)
    assert uncertain.speaker_id == UNCERTAIN_SPEAKER_ID
    assert uncertain.speaker_label == "Uncertain"
    assert len([k for k in diarizer.get_profiles() if k != UNCERTAIN_SPEAKER_ID]) == 5


def test_diarizer_splits_frequent_speaker_changes() -> None:
    """Verifies split_on_speaker_changes separates two distinct voices in a continuous stream."""
    diarizer = SpeakerDiarizer()
    v1 = _synth_voice_tone([130.0, 410.0, 950.0], 2.4)
    silence = np.zeros(int(0.25 * SAMPLE_RATE), dtype=np.float32)
    v2 = _synth_voice_tone([560.0, 1750.0, 3900.0], 2.4)
    combined = np.concatenate((v1, silence, v2))

    parts = diarizer.split_on_speaker_changes(combined)
    assert len(parts) >= 2
    first = diarizer.identify(parts[0])
    last = diarizer.identify(parts[-1])
    assert first.speaker_id != last.speaker_id


def test_real_neural_wespeaker_and_parakeet_scenarios(tmp_path: Path) -> None:
    """Runs live WeSpeaker ResNet34-LM + Silero VAD + NVIDIA Parakeet TDT v2 on real spoken audio."""
    spk_path, vad_path, para_dir = _find_local_models()
    if not (spk_path and vad_path and para_dir):
        pytest.skip("Local ONNX models not cached on runner; unit tests cover clustering.")

    resolved = ResolvedAsrPaths(
        vad_model=vad_path,
        family=AsrFamily.PARAKEET_TRANSDUCER,
        tokens=str(Path(para_dir) / "tokens.txt"),
        encoder=str(Path(para_dir) / "encoder.int8.onnx"),
        decoder=str(Path(para_dir) / "decoder.int8.onnx"),
        joiner=str(Path(para_dir) / "joiner.int8.onnx"),
        speaker_model=spk_path,
    )
    engine = AsrEngine()
    engine.load_models(resolved)
    assert engine.diarizer.has_neural_extractor

    # Generate two distinct SAPI speakers (David + Zira), and derive 5 distinct voices total
    david_wav = tmp_path / "david.wav"
    zira_wav = tmp_path / "zira.wav"
    if not (_synth_sapi_wav("David", "Good morning everyone, let us review the sprint metrics and release plan.", david_wav)
            and _synth_sapi_wav("Zira", "I finished testing the dashboard and deployment workflow this afternoon.", zira_wav)):
        pytest.skip("Windows SAPI David/Zira voices unavailable.")

    d_samples = read_wav_16k_mono(str(david_wav))
    z_samples = read_wav_16k_mono(str(zira_wav))
    d2_wav = tmp_path / "david_2.wav"
    _synth_sapi_wav("David", "Let us finalize the verification checklist before Friday morning.", d2_wav)
    d2_samples = read_wav_16k_mono(str(d2_wav))

    # 1) Single-speaker test (David speaking twice separated by pause) -> stays 1 speaker
    gap = np.zeros(int(0.8 * SAMPLE_RATE), dtype=np.float32)
    single_wav = tmp_path / "single.wav"
    _write_wav_16k(single_wav, np.concatenate((d_samples, gap, d2_samples)))
    single_res = engine.transcribe_wav_file(str(single_wav))
    assert len(single_res) >= 1
    non_uncertain_single = {r.speaker_id for r in single_res if r.speaker_id != UNCERTAIN_SPEAKER_ID}
    assert len(non_uncertain_single) == 1
    assert all(r.speaker_label != "Meeting Audio" for r in single_res)
    assert any("sprint" in r.text.lower() or "metrics" in r.text.lower() for r in single_res)

    # 2) Multi-speaker conversation (David -> Zira -> David) -> identifies 2 speakers and returns to Person 1
    two_wav = tmp_path / "two_speakers.wav"
    _write_wav_16k(two_wav, np.concatenate((d_samples, gap, z_samples, gap, d2_samples)))
    two_res = engine.transcribe_wav_file(str(two_wav))
    assert len(two_res) >= 3
    ids = [r.speaker_id for r in two_res if r.speaker_id != UNCERTAIN_SPEAKER_ID]
    assert len(set(ids)) == 2
    assert ids[0] == ids[-1], f"Expected Person 1 to keep consistent label: {two_res}"
    assert ids[1] != ids[0]

    # 3) Background noise & overlapping speech test -> doesn't crash & doesn't explode fake speakers
    rng = np.random.default_rng(7)
    n_len = min(len(d_samples), len(z_samples))
    overlap = 0.5 * d_samples[:n_len] + 0.5 * z_samples[:n_len]
    noisy_david = d_samples + rng.normal(0.0, 0.035, size=len(d_samples)).astype(np.float32)
    noisy_wav = tmp_path / "noisy_overlap.wav"
    _write_wav_16k(noisy_wav, np.concatenate((d_samples, gap, noisy_david, gap, overlap * 0.25)))
    noisy_res = engine.transcribe_wav_file(str(noisy_wav))
    assert len(noisy_res) >= 2
    assert len([k for k in engine.get_detected_speakers() if k != UNCERTAIN_SPEAKER_ID]) <= 2

    # 4) Five-speaker neural test (David, Zira, + 3 distinct formant-shifted voices)
    v3 = _formant_shift(d_samples, 0.78)   # deep baritone
    v4 = _formant_shift(z_samples, 1.24)   # bright alto
    v5 = _formant_shift(d2_samples, 1.62)  # distinct high voice
    five_wav = tmp_path / "five_speakers.wav"
    _write_wav_16k(five_wav, np.concatenate((d_samples, gap, z_samples, gap, v3, gap, v4, gap, v5)))
    five_res = engine.transcribe_wav_file(str(five_wav))
    distinct_five = {r.speaker_id for r in five_res if r.speaker_id != UNCERTAIN_SPEAKER_ID}
    assert len(distinct_five) >= 4, f"Expected >=4 distinct neural speakers, got {distinct_five}"

    # Optional recording supplied by the developer, outside the repository.
    scratch_3m = os.environ.get("ECHONOTE_TEST_WAV")
    if scratch_3m:
        res_3m = engine.transcribe_wav_file(scratch_3m)
        assert len(res_3m) >= 5
        joined = " ".join(r.text.lower() for r in res_3m)
        assert "echonote" in joined or "meeting" in joined or "dashboard" in joined


def test_long_15min_meeting_post_rename_reassignment_persistence_and_export(tmp_path: Path) -> None:
    """Validates 15-min meeting summarization, global Manage Speakers, Skip for Now, segment edits, reopening, and export."""
    storage = MeetingStorage()
    summarizer = SummarizerService()
    settings = EchoNoteSettings(
        custom_meetings_root=str(tmp_path),
        llm_backend=LlmBackendMode.OFFLINE_ML,
    )

    started = datetime(2026, 12, 3, 9, 0, 0)
    ended = started + timedelta(minutes=15, seconds=20)
    draft = storage.create_draft_folder(started, str(tmp_path))

    # Build 120 realistic turns across 5 speakers over 15 minutes (~7.5s cadence)
    scripted_turns = [
        ("spk_1", "Person 1", "Good morning everyone, let's kick off our Q4 release readiness review."),
        ("spk_2", "Person 2", "I completed the dashboard development and deployed the analytics charts."),
        ("spk_3", "Person 3", "We need to verify data accuracy across the billing tables before Friday."),
        ("spk_4", "Person 4", "I will take care of automated regression testing and load benchmarks."),
        ("spk_5", "Person 5", "The CI pipeline risk is blocking our Windows installer signing step."),
        ("spk_1", "Person 1", "Okay, we agreed to freeze schema changes by 5 PM tomorrow."),
    ]
    segments: list[TranscriptSegment] = []
    for idx in range(120):
        sid, slabel, txt = scripted_turns[idx % len(scripted_turns)]
        segments.append(
            TranscriptSegment(
                timestamp=(started + timedelta(seconds=idx * 7)).isoformat(),
                source="system",
                speaker_id=sid,
                speaker_label=slabel,
                confidence=0.91,
                text=txt,
                segment_id=f"seg_{idx:03d}",
            )
        )

    # Intentionally misassign one segment to Person 2 so we can test manual segment reassignment
    segments[4].speaker_id = "spk_2"
    segments[4].speaker_label = "Person 2"

    analysis = summarizer.analyze(segments, settings)
    assert len(analysis.executive_summary.split()) >= 25
    assert analysis.important_points
    assert any("Owner:" in item for item in analysis.action_items)

    record = storage.save_final_meeting(
        draft_folder=draft,
        started_at=started,
        ended_at=ended,
        segments=segments,
        analysis=analysis,
        custom_root=str(tmp_path),
    )

    # Check Skip for Now behavior (preserve Person 1..5 defaults)
    skipped_record = storage.apply_speaker_updates(
        record=record,
        rename_map={},
        summarizer=summarizer,
        settings=settings,
        reanalyze=False,
    )
    assert skipped_record.speakers["spk_1"].display_name == "Person 1"

    # Now apply Manage Speakers renames + per-segment override for seg_004 back to spk_5
    rename_map = {
        "spk_1": "Venkatesh",
        "spk_2": "Rahul",
        "spk_3": "Ganesh",
        "spk_4": "Sanjana",
        "spk_5": "",  # Left blank -> retains Person 5
    }
    updated = storage.apply_speaker_updates(
        record=skipped_record,
        rename_map=rename_map,
        segment_overrides={"seg_004": "spk_5"},
        summarizer=summarizer,
        settings=settings,
        reanalyze=True,
    )

    assert updated.speakers["spk_1"].display_name == "Venkatesh"
    assert updated.speakers["spk_2"].display_name == "Rahul"
    assert updated.speakers["spk_3"].display_name == "Ganesh"
    assert updated.speakers["spk_4"].display_name == "Sanjana"
    assert updated.speakers["spk_5"].display_name == "Person 5"

    # Check segment override took effect and original spoken text remained untouched
    seg4 = next(s for s in updated.segments if s.segment_id == "seg_004")
    assert seg4.speaker_id == "spk_5"
    assert seg4.speaker_label == "Person 5"
    assert seg4.text == scripted_turns[4][2]

    # Verify global updates across all 3 Markdown files
    full_md = Path(updated.full_notes_path).read_text(encoding="utf-8")
    summary_md = Path(updated.summary_path).read_text(encoding="utf-8")
    highlights_md = Path(updated.highlights_path).read_text(encoding="utf-8")

    assert "Venkatesh:" in full_md
    assert "Rahul:" in full_md
    assert "Ganesh:" in full_md
    assert "Sanjana:" in full_md
    assert "Person 1:" not in full_md
    assert "Venkatesh" in summary_md or "Rahul" in summary_md
    assert "Sanjana" in highlights_md or "Ganesh" in highlights_md

    # Verify reopening persisted meeting from disk preserves custom names & segments
    reopened = storage.load_all(str(tmp_path))
    assert len(reopened) == 1
    assert reopened[0].speakers["spk_1"].custom_name == "Venkatesh"
    assert reopened[0].speakers["spk_5"].display_name == "Person 5"
    assert next(s for s in reopened[0].segments if s.segment_id == "seg_004").speaker_id == "spk_5"

    # Verify Combined Markdown Export reflects updated speaker attribution
    export_file = tmp_path / "exported_notes.md"
    storage.export_combined_markdown(reopened[0], export_file)
    exported_txt = export_file.read_text(encoding="utf-8")
    assert "Venkatesh:" in exported_txt
    assert "## Executive Summary" in exported_txt
    assert "## Things To Do (Action Items)" in exported_txt


def test_controller_audio_source_isolation_pause_resume_and_ui_offscreen(tmp_path: Path, qapp) -> None:
    """Verifies System-Only vs System+Mic audio filtering, Pause/Resume timing, and PySide6 offscreen UI."""
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

    storage = MeetingStorage()
    ctrl = EchoNoteController(storage=storage)
    ctrl.settings = EchoNoteSettings(
        custom_meetings_root=str(tmp_path),
        save_audio_backup=True,
        llm_backend=LlmBackendMode.OFFLINE_ML,
    )

    # System-Only mode MUST drop mic chunks and keep system chunks
    ctrl.set_capture_mode(AudioCaptureMode.SYSTEM_ONLY)
    assert ctrl.settings.capture_mic is False
    assert ctrl.settings.capture_system is True

    ctrl.status = ListenerStatus.LISTENING
    ctrl._begin_active_session()

    mic_pcm = (np.ones(1600, dtype=np.int16) * 5000).tobytes()
    sys_pcm = (np.ones(1600, dtype=np.int16) * 4000).tobytes()
    ctrl._process_chunk(AudioChunk(source="mic", pcm16=mic_pcm, rms=0.35))
    assert ctrl.current_rms == 0.0, "Mic chunk leaked into SYSTEM_ONLY mode!"

    ctrl._process_chunk(AudioChunk(source="system", pcm16=sys_pcm, rms=0.25))
    assert ctrl.current_rms == pytest.approx(0.25)

    # Pause drops incoming chunks and freezes RMS
    ctrl.toggle_pause()
    assert ctrl.status == ListenerStatus.PAUSED
    assert ctrl.current_rms == 0.0
    ctrl._process_chunk(AudioChunk(source="system", pcm16=sys_pcm, rms=0.40))
    assert ctrl.current_rms == 0.0

    # Resume restores listening state
    ctrl.toggle_pause()
    assert ctrl.status == ListenerStatus.LISTENING

    # Stop current listening session before switching capture mode (live mode intentionally locks capture source)
    if ctrl._wav_writer is not None:
        ctrl._wav_writer.close()
        ctrl._wav_writer = None
    ctrl.status = ListenerStatus.IDLE

    # System + Mic mode accepts mic chunks again
    ctrl.set_capture_mode(AudioCaptureMode.SYSTEM_AND_MIC)
    ctrl.status = ListenerStatus.LISTENING
    ctrl._begin_active_session()
    ctrl._process_chunk(AudioChunk(source="mic", pcm16=mic_pcm, rms=0.33))
    assert ctrl.current_rms == pytest.approx(0.33)

    if ctrl._wav_writer is not None:
        ctrl._wav_writer.close()
        ctrl._wav_writer = None
    ctrl.shutdown()


def test_ui_main_window_and_manage_speakers_dialog_render(tmp_path: Path, qapp) -> None:
    """Smoke-tests EchoNoteMainWindow, ListenerPage, LibraryPage, and ManageSpeakersDialog offscreen."""
    from echonote.ui.main_window import EchoNoteMainWindow
    from echonote.ui.speaker_widgets import ManageSpeakersDialog

    storage = MeetingStorage()
    summarizer = SummarizerService(ModelManager(models_root=tmp_path))
    settings = EchoNoteSettings(
        custom_meetings_root=str(tmp_path),
        llm_backend=LlmBackendMode.OFFLINE_ML,
    )
    started = datetime(2026, 12, 3, 10, 0, 0)
    segs = [
        TranscriptSegment(
            timestamp=started.isoformat(),
            source="system",
            speaker_id="spk_1",
            speaker_label="Person 1",
            text="Let's confirm the deployment steps today.",
        ),
        TranscriptSegment(
            timestamp=(started + timedelta(seconds=5)).isoformat(),
            source="system",
            speaker_id="spk_2",
            speaker_label="Person 2",
            text="CI and EXE verification checks passed.",
        ),
    ]
    rec = storage.save_final_meeting(
        draft_folder=None,
        started_at=started,
        ended_at=started + timedelta(minutes=2),
        segments=segs,
        analysis=summarizer.analyze(segs, settings),
        custom_root=str(tmp_path),
    )

    ctrl = EchoNoteController(storage=storage)
    ctrl.settings = settings
    # Prevent auto-model load threads or capture errors during smoke render
    ctrl.load_saved_asr_async = lambda: None  # type: ignore[method-assign]
    win = EchoNoteMainWindow(ctrl)
    win.show()
    qapp.processEvents()

    assert win.windowTitle().startswith("EchoNote v1.0.3")
    assert len(win.library_page.doc_tabs.items) == 5
    assert not hasattr(win.models_page, "cmb_asr")
    assert not hasattr(win.models_page, "cmb_local_llm")

    applied_maps: list[dict[str, str]] = []
    dlg = ManageSpeakersDialog(rec, on_apply_cb=applied_maps.append, parent=win)
    dlg.panel._inputs["spk_1"].setText("Venkatesh")
    dlg.panel._inputs["spk_2"].setText("Rahul")
    dlg.panel.btn_apply.click()
    qapp.processEvents()

    assert applied_maps == [{"spk_1": "Venkatesh", "spk_2": "Rahul"}]

    # Also verify LibraryPage Manage Speakers tab renders dark-themed without white QScrollArea washout
    win.library_page.select_meeting_by_id(rec.id)
    win.library_page.doc_tabs.setCurrentItem("speakers")
    win.library_page._switch_tab("speakers")
    qapp.processEvents()
    assert win.library_page.manage_speakers_panel._rows_area.viewport().styleSheet() == "background: transparent;"
    win.library_page.manage_speakers_panel._inputs["spk_1"].setText("Venkatesh")
    win.library_page.manage_speakers_panel.btn_apply.click()
    qapp.processEvents()
    win.quit_app()


def test_video_note_taker_mode_3files_without_speakers_and_ui_switch(tmp_path: Path, qapp) -> None:
    """Verifies switching between Meeting Mode and Video Note-Taker Mode, media extraction, and 3 speaker-free files."""
    from echonote.media_extractor import extract_audio_from_media, is_media_url
    from echonote.models import AppMode
    from echonote.ui.main_window import EchoNoteMainWindow

    assert is_media_url("https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    assert not is_media_url(r"C:\Videos\lecture.mp4")

    # Test QAudioDecoder / WAV extraction path
    test_wav = tmp_path / "course_intro.wav"
    _write_wav_16k(test_wav, _synth_voice_tone([180.0, 420.0, 960.0], 1.5))
    samples, hint = extract_audio_from_media(str(test_wav))
    assert len(samples) > 16000
    assert hint == "course intro"

    storage = MeetingStorage()
    summarizer = SummarizerService(ModelManager(models_root=tmp_path))
    settings = EchoNoteSettings(
        custom_meetings_root=str(tmp_path),
        note_mode=AppMode.VIDEO,
        llm_backend=LlmBackendMode.OFFLINE_ML,
    )
    now = datetime(2026, 12, 3, 11, 0, 0)

    video_segs = [
        TranscriptSegment(
            timestamp=now.isoformat(),
            source="video",
            speaker_id="",
            speaker_label="",
            text="In this tutorial, we explain how indexes speed up relational database queries.",
        ),
        TranscriptSegment(
            timestamp=(now + timedelta(seconds=12)).isoformat(),
            source="video",
            speaker_id="",
            speaker_label="",
            text="Make sure to benchmark B-tree lookups and remember to avoid over-indexing write-heavy tables.",
        ),
    ]
    analysis = summarizer.analyze(video_segs, settings, title_hint="Database Indexing Course", video_mode=True)
    rec = storage.save_final_meeting(
        draft_folder=None,
        started_at=now,
        ended_at=now + timedelta(minutes=4),
        segments=video_segs,
        analysis=analysis,
        speakers={},
        custom_root=str(tmp_path),
        note_mode=AppMode.VIDEO.value,
    )

    assert rec.note_mode == "video"
    assert rec.speakers == {}
    full_md = Path(rec.full_notes_path).read_text(encoding="utf-8")
    summary_md = Path(rec.summary_path).read_text(encoding="utf-8")
    highlights_md = Path(rec.highlights_path).read_text(encoding="utf-8")

    assert "Complete Video Notes" in full_md
    assert "Person 1:" not in full_md
    assert "Owner:" not in highlights_md
    assert "Executive Summary" in summary_md
    assert "Follow-Ups" in highlights_md

    # Verify reopening preserves video note_mode cleanly and Controller/UI mode switching works
    reopened = storage.load_all(str(tmp_path))
    assert len(reopened) == 1 and reopened[0].note_mode == "video"

    ctrl = EchoNoteController(storage=storage)
    ctrl.settings = EchoNoteSettings(custom_meetings_root=str(tmp_path), note_mode=AppMode.MEETING)
    ctrl.load_saved_asr_async = lambda: None  # type: ignore[method-assign]
    win = EchoNoteMainWindow(ctrl)
    win.show()
    qapp.processEvents()

    assert "v1.0.3" in win.windowTitle()
    ctrl.set_note_mode(AppMode.VIDEO)
    win.listener_page.refresh()
    qapp.processEvents()
    assert ctrl.settings.note_mode == AppMode.VIDEO
    assert ctrl.settings.capture_mode == AudioCaptureMode.SYSTEM_ONLY
    assert win.listener_page.video_bar.isVisible()

    ctrl.set_note_mode(AppMode.MEETING)
    win.listener_page.refresh()
    qapp.processEvents()
    assert ctrl.settings.note_mode == AppMode.MEETING
    assert not win.listener_page.video_bar.isVisible()

    win.library_page.select_meeting_by_id(rec.id)
    qapp.processEvents()
    assert not win.library_page.doc_tabs.items["speakers"].isVisible()

    # Flush UI removes items from the UI list ONLY while leaving disk folders intact
    assert win.library_page.list_widget.count() == 1
    win.library_page.btn_flush_ui.click()
    qapp.processEvents()
    assert win.library_page.list_widget.count() == 0
    assert Path(rec.folder_path).exists() and Path(rec.full_notes_path).exists()

    # Reopening respects persisted hidden_meeting_folders while still allowing newly saved notes
    ctrl2 = EchoNoteController(storage=storage)
    ctrl2.settings = ctrl.settings
    ctrl2.refresh_library()
    assert len(ctrl2.meetings) == 0

    win.quit_app()


def test_nemotron_presets_and_nvidia_nim_settings(tmp_path: Path, monkeypatch) -> None:
    """Verifies NVIDIA Nemotron 3 Ultra NIM & Nemotron 3 Nano 4B GGUF auto-selection & wiring."""
    import json
    from echonote.model_manager import LLM_PRESETS
    from echonote.models import AsrPreset, LocalLlmPreset

    spec = LLM_PRESETS[LocalLlmPreset.NEMOTRON_3_NANO_4B]
    assert "Nemotron 3" in spec.display_name
    assert spec.file_name == "NVIDIA-Nemotron3-Nano-4B-Q4_K_M.gguf"

    # Legacy config auto-upgrades to Parakeet TDT v2 + Nemotron 3 Nano 4B + Nemotron 3 Ultra 550B
    cfg_file = tmp_path / "settings.json"
    cfg_file.write_text(
        json.dumps({
            "asr_preset": "whisperTinyEn",
            "local_llm_preset": "nemotron4Mini4B",
            "nvidia_model": "nvidia/llama-3.3-nemotron-super-49b-v1.5",
        }),
        encoding="utf-8",
    )
    monkeypatch.setattr(EchoNoteSettings, "config_path", staticmethod(lambda: cfg_file))
    migrated = EchoNoteSettings.load()
    assert migrated.asr_preset == AsrPreset.PARAKEET_TDT_V2
    assert migrated.local_llm_preset == LocalLlmPreset.NEMOTRON_3_NANO_4B
    assert migrated.nvidia_model == "nvidia/nemotron-3-ultra-550b-a55b"

    mm = ModelManager(models_root=tmp_path)
    llm_dir = tmp_path / "llm"
    llm_dir.mkdir(parents=True, exist_ok=True)
    fake_gguf = llm_dir / spec.file_name
    fake_gguf.write_bytes(b"GGUF" + b"\x00" * 10_000_050)
    assert mm.is_llm_ready(LocalLlmPreset.NEMOTRON_3_NANO_4B)
    assert mm.resolve_llm_model(LocalLlmPreset.NEMOTRON_3_NANO_4B) == str(fake_gguf)

    # Verify NVIDIA NIM backend falls back cleanly to Offline ML when key is blank / unreachable
    summarizer = SummarizerService(model_manager=mm)
    settings = EchoNoteSettings(
        llm_backend=LlmBackendMode.NVIDIA_NIM,
        nvidia_api_key="",
        custom_meetings_root=str(tmp_path),
    )
    segs = [
        TranscriptSegment(
            timestamp=datetime(2026, 12, 3, 12, 0).isoformat(),
            source="system",
            speaker_id="spk_1",
            speaker_label="Person 1",
            text="I will benchmark Nemotron 3 Ultra summarization quality across action items by Friday.",
        )
    ]
    res = summarizer.analyze(segs, settings)
    assert res.important_points and res.action_items


def test_security_encryption_url_validation_and_tar_slip_protection(tmp_path: Path, qapp, monkeypatch) -> None:
    """Verifies DPAPI key protection, URL/SSRF allowlists, secret redaction, and Tar/Zip-Slip defense."""
    import tarfile
    import zipfile

    from echonote.security import (
        protect_secret,
        redact_sensitive_text,
        safe_extract_tar,
        safe_extract_zip,
        unprotect_secret,
        validate_https_download_url,
        validate_ollama_base_url,
        validate_public_media_url,
    )

    secret_val = "nvapi-super-secret-token-123456"
    enc = protect_secret(secret_val)
    assert enc != secret_val
    assert enc.startswith(("dpapi:v1:", "sec:v1:"))
    assert unprotect_secret(enc) == secret_val

    monkeypatch.setattr(EchoNoteSettings, "config_path", classmethod(lambda cls: tmp_path / "settings.json"))
    st = EchoNoteSettings(nvidia_api_key=secret_val, gemini_api_key="AIzaSySecret1234567890")
    st.save()
    raw_json = (tmp_path / "settings.json").read_text(encoding="utf-8")
    assert secret_val not in raw_json
    assert "AIzaSySecret1234567890" not in raw_json
    loaded = EchoNoteSettings.load()
    assert loaded.nvidia_api_key == secret_val
    assert loaded.gemini_api_key == "AIzaSySecret1234567890"

    assert validate_https_download_url("https://huggingface.co/nvidia/test/model.gguf").startswith("https://")
    assert validate_https_download_url("https://us.aws.cdn.hf.co/repos/nemotron.gguf").startswith("https://")
    assert validate_https_download_url("https://release-assets.githubusercontent.com/model.onnx").startswith("https://")
    with pytest.raises(ValueError):
        validate_https_download_url("http://huggingface.co/model.gguf")
    with pytest.raises(ValueError):
        validate_https_download_url("https://evil.example.com/payload.gguf")

    assert validate_public_media_url("https://www.youtube.com/watch?v=dQw4w9WgXcQ").startswith("https://")
    for bad in ("file:///etc/passwd", "http://youtube.com/watch?v=1", "https://127.0.0.1/a", "https://169.254.169.254/latest"):
        with pytest.raises(ValueError):
            validate_public_media_url(bad)

    assert validate_ollama_base_url("http://localhost:11434") == "http://localhost:11434"
    with pytest.raises(ValueError):
        validate_ollama_base_url("http://remote-ollama.example.com:11434")

    redacted = redact_sensitive_text("Failed call with Bearer gsk_secret_token_999 and nvapi-abc12345678")
    assert "gsk_secret_token_999" not in redacted
    assert "nvapi-abc12345678" not in redacted

    # Tar-Slip & Zip-Slip defense
    evil_zip = tmp_path / "evil.zip"
    with zipfile.ZipFile(evil_zip, "w") as zf:
        zf.writestr("../../pwned.txt", "bad")
    with pytest.raises(ValueError):
        safe_extract_zip(evil_zip, tmp_path / "unzip_target")

    evil_tar = tmp_path / "evil.tar"
    with tarfile.open(evil_tar, "w") as tf:
        import io
        info = tarfile.TarInfo("../escape.txt")
        data = b"bad"
        info.size = len(data)
        tf.addfile(info, io.BytesIO(data))
    with pytest.raises(ValueError):
        safe_extract_tar(evil_tar, tmp_path / "untar_target")

    ctrl = EchoNoteController(storage=MeetingStorage())
    ctrl.settings = st
    ctrl.wipe_saved_api_keys()
    assert ctrl.settings.nvidia_api_key == ""
    assert ctrl.settings.gemini_api_key == ""
    assert ctrl.settings.groq_api_key == ""


def test_diarizer_global_recluster_merges_edge_duplicates_and_guards_short_turns() -> None:
    """Verifies TitaNet-Large multi-exemplar + recluster_session eliminates same-speaker duplicates."""
    from echonote.diarizer import _SessionObs
    from echonote.models import SpeakerProfile, speaker_color_for_index

    d = SpeakerDiarizer()
    # Simulate neural session observations directly
    d._profiles = {
        "spk_1": SpeakerProfile("spk_1", "Person 1", color_hex=speaker_color_for_index(1)),
        "spk_2": SpeakerProfile("spk_2", "Person 2", color_hex=speaker_color_for_index(2)),
        "spk_3": SpeakerProfile("spk_3", "Person 3", color_hex=speaker_color_for_index(3)),
    }
    e1 = np.array([0.96, 0.25, 0.0, 0.0], dtype=np.float32)
    e1 /= np.linalg.norm(e1)
    e1_edge = np.array([0.52, 0.85, 0.0, 0.0], dtype=np.float32)
    e1_edge /= np.linalg.norm(e1_edge)
    e2 = np.array([0.05, 0.02, 0.99, 0.0], dtype=np.float32)
    e2 /= np.linalg.norm(e2)

    from echonote.diarizer import _SpeakerCluster
    d._clusters = [
        _SpeakerCluster("spk_1", e1.copy(), [e1.copy()], 2),
        _SpeakerCluster("spk_2", e2.copy(), [e2.copy()], 1),
        _SpeakerCluster("spk_3", e1_edge.copy(), [e1_edge.copy()], 1),
    ]
    d._observations = [
        _SessionObs(0, e1, int(2.4 * SAMPLE_RATE), 0.05, False, "spk_1"),
        _SessionObs(1, e2, int(2.5 * SAMPLE_RATE), 0.05, False, "spk_2"),
        _SessionObs(2, e1_edge, int(2.1 * SAMPLE_RATE), 0.05, False, "spk_3"),
    ]
    # Pretend neural extractor active for neural merge thresholds
    d._extractor = object()  # type: ignore[assignment]
    segs = [
        TranscriptSegment(timestamp="2026-12-03T10:00:00", source="system", speaker_id="spk_1", speaker_label="Person 1", text="one"),
        TranscriptSegment(timestamp="2026-12-03T10:00:05", source="system", speaker_id="spk_2", speaker_label="Person 2", text="two"),
        TranscriptSegment(timestamp="2026-12-03T10:00:10", source="system", speaker_id="spk_3", speaker_label="Person 3", text="one edge"),
    ]
    merged_segs, profs = d.recluster_session(segs)
    d._extractor = None
    assert len(profs) == 2
    assert [s.speaker_id for s in merged_segs] == ["spk_1", "spk_2", "spk_1"]


def test_video_and_meeting_elapsed_timestamps(tmp_path: Path) -> None:
    """Verifies video & live-meeting elapsed timestamps (MM:SS / HH:MM:SS) and legacy JSON fallback."""
    from dataclasses import asdict
    from echonote.models import AppMode

    s0 = TranscriptSegment(
        timestamp="2026-12-03T16:30:12",
        source="video",
        text="Welcome to the architecture walkthrough.",
        offset_seconds=0.0,
    )
    s1 = TranscriptSegment(
        timestamp="2026-12-03T16:31:36",
        source="system",
        speaker_id="spk_1",
        speaker_label="Person 1",
        text="Latency dropped below twenty milliseconds.",
        offset_seconds=84.4,
    )
    s2 = TranscriptSegment(
        timestamp="2026-12-03T17:31:13",
        source="video",
        text="Wrapping up the final Q&A section.",
        offset_seconds=3661.0,
    )
    legacy = TranscriptSegment(
        **{"timestamp": "2026-12-03T16:45:09", "source": "mic", "text": "Legacy note."}
    )

    assert s0.clock_str == "00:00"
    assert s1.clock_str == "01:24"
    assert s2.clock_str == "01:01:01"
    assert legacy.offset_seconds is None
    assert legacy.clock_str == "16:45:09"

    # Dict round-trip preserves offset_seconds
    rt = TranscriptSegment(**asdict(s1))
    assert rt.offset_seconds == pytest.approx(84.4)
    assert rt.clock_str == "01:24"

    # Storage 3-file persistence uses video/elapsed timestamps in both Video & Meeting modes
    storage = MeetingStorage()
    summarizer = SummarizerService(ModelManager(models_root=tmp_path))
    started = datetime(2026, 12, 3, 16, 30, 0)
    rec_video = storage.save_final_meeting(
        draft_folder=None,
        started_at=started,
        ended_at=started + timedelta(seconds=3661),
        segments=[s0, s2],
        analysis=summarizer.analyze(
            [s0, s2],
            EchoNoteSettings(note_mode=AppMode.VIDEO, llm_backend=LlmBackendMode.OFFLINE_ML),
            video_mode=True,
        ),
        speakers={},
        custom_root=str(tmp_path),
        note_mode=AppMode.VIDEO.value,
    )
    video_md = Path(rec_video.full_notes_path).read_text(encoding="utf-8")
    assert "**[00:00]**" in video_md
    assert "**[01:01:01]**" in video_md
    assert "**[16:30:12]**" not in video_md

    rec_mtg = storage.save_final_meeting(
        draft_folder=None,
        started_at=started,
        ended_at=started + timedelta(seconds=120),
        segments=[s1],
        analysis=summarizer.analyze(
            [s1],
            EchoNoteSettings(note_mode=AppMode.MEETING, llm_backend=LlmBackendMode.OFFLINE_ML),
            video_mode=False,
        ),
        speakers={},
        custom_root=str(tmp_path),
        note_mode=AppMode.MEETING.value,
    )
    mtg_md = Path(rec_mtg.full_notes_path).read_text(encoding="utf-8")
    assert "**[01:24] Person 1:**" in mtg_md
    assert "**[16:31:36]" not in mtg_md
    reloaded = storage.load_all(custom_root=str(tmp_path))
    assert any(r.id == rec_mtg.id and r.segments[0].clock_str == "01:24" for r in reloaded)


def test_explaination_md_all_topics_workflows_and_speaker_rename(tmp_path: Path, qapp) -> None:
    """Verifies explaination.md covers every topic, simple meanings, speaker flow, examples & PNG workflow diagrams."""
    storage = MeetingStorage()
    summarizer = SummarizerService(ModelManager(models_root=tmp_path))
    started = datetime(2026, 12, 7, 10, 0, 0)
    segs = [
        TranscriptSegment(
            timestamp=started.isoformat(),
            source="system",
            speaker_id="spk_1",
            speaker_label="Person 1",
            offset_seconds=0.0,
            text="First topic is neural tokenization, which splits raw sentences into subword numbers so transformers can process text.",
        ),
        TranscriptSegment(
            timestamp=(started + timedelta(seconds=65)).isoformat(),
            source="system",
            speaker_id="spk_2",
            speaker_label="Person 2",
            offset_seconds=65.0,
            text="For example, the word transformers splits into transform and ers with token IDs 4201 and 88.",
        ),
        TranscriptSegment(
            timestamp=(started + timedelta(seconds=180)).isoformat(),
            source="system",
            speaker_id="spk_1",
            speaker_label="Person 1",
            offset_seconds=180.0,
            text="Second topic is self-attention, where each token looks at every other word in the window to resolve context and pronouns.",
        ),
        TranscriptSegment(
            timestamp=(started + timedelta(seconds=260)).isoformat(),
            source="system",
            speaker_id="spk_2",
            speaker_label="Person 2",
            offset_seconds=260.0,
            text="Suppose a class sentence mentions battery drain 30 percent, attention links percent directly back to battery.",
        ),
        TranscriptSegment(
            timestamp=(started + timedelta(seconds=390)).isoformat(),
            source="system",
            speaker_id="spk_1",
            speaker_label="Person 1",
            offset_seconds=390.0,
            text="Third topic is quantization like Q4_K_M, which shrinks 4-billion-parameter weights to 2.6 GB so laptops run offline.",
        ),
    ]
    analysis = summarizer.analyze(
        segs,
        EchoNoteSettings(custom_meetings_root=str(tmp_path), llm_backend=LlmBackendMode.OFFLINE_ML),
    )
    assert len(analysis.topic_explanations) >= 3

    rec = storage.save_final_meeting(
        draft_folder=None,
        started_at=started,
        ended_at=started + timedelta(minutes=7),
        segments=segs,
        analysis=analysis,
        custom_root=str(tmp_path),
    )

    exp_docx = Path(rec.folder_path) / "explanation.pdf"
    exp_md = Path(rec.folder_path) / "explaination.md"
    assert rec.explanation_path == str(exp_docx)
    assert exp_docx.exists() and exp_docx.stat().st_size > 2000
    assert exp_md.exists()

    text = pdf_text(exp_docx).lower()
    assert all(t in text for t in ("tokenization", "attention", "quantization"))
    assert exp_docx.read_bytes().count(b"/Subtype /Image") >= 3
    assert not (exp_docx.parent / "explanation.docx").exists()

    content = exp_md.read_text(encoding="utf-8")
    assert "## Topics Covered & Visual Explanations" in content
    assert "diagrams/topic_1.png" in content
    assert (Path(rec.folder_path) / "diagrams" / "topic_1.png").exists()

    # Verify table-transform archetype (e.g., Power Query Group By) renders a valid visual PNG
    pq_seg = TranscriptSegment(
        timestamp=started.isoformat(),
        source="video",
        offset_seconds=0.0,
        text="Power Query Group By aggregates rows by Category and computes Total Sales sum across each group.",
    )
    pq_an = summarizer.analyze(
        [pq_seg],
        EchoNoteSettings(custom_meetings_root=str(tmp_path), llm_backend=LlmBackendMode.OFFLINE_ML),
        title_hint="Power Query Group By",
        video_mode=True,
    )
    pq_rec = storage.save_final_meeting(
        draft_folder=None,
        started_at=started,
        ended_at=started + timedelta(minutes=3),
        segments=[pq_seg],
        analysis=pq_an,
        custom_root=str(tmp_path),
        note_mode="video",
    )
    assert (Path(pq_rec.folder_path) / "diagrams" / "topic_1.png").stat().st_size > 5000
    assert "power query" in pdf_text(pq_rec.explanation_path).lower()

    # Renaming Person 1 -> Prof. Priya propagates across 01_Full_Meeting_Notes + 02_Summary + explanation.pdf cleanly
    updated = storage.apply_speaker_updates(
        record=rec,
        rename_map={"spk_1": "Prof. Priya"},
    )
    assert Path(updated.explanation_path).exists()
    assert "Prof. Priya" in Path(updated.full_notes_path).read_text(encoding="utf-8")
    assert "Person 1" not in Path(updated.full_notes_path).read_text(encoding="utf-8")


def test_upload_notes_md_to_explaination_and_auto_download(tmp_path: Path, qapp, monkeypatch) -> None:
    """Verifies uploading 01_Full_Meeting_Notes.md generates explanation.pdf & real ModelManager auto-download runs on init."""
    import time
    import zipfile
    from echonote.models import AsrPreset

    # Exercise the REAL ModelManager (never stubbing is_ready/get_models_root) and block only network download
    attempted_urls: list[str] = []

    def fake_download(url: str, dest: Path, on_progress) -> None:
        attempted_urls.append(url)
        raise RuntimeError("offline test stub stop")

    mm = ModelManager(models_root=tmp_path)
    monkeypatch.setattr(mm, "_search_roots", lambda: [tmp_path])
    monkeypatch.setattr(mm, "_download_file", fake_download)

    ctrl = EchoNoteController(
        model_manager=mm,
        storage=MeetingStorage(),
        auto_download_missing=True,
    )
    ctrl.settings = EchoNoteSettings(
        custom_meetings_root=str(tmp_path),
        llm_backend=LlmBackendMode.OFFLINE_ML,
    )
    ctrl.initialize()
    deadline = time.time() + 3.0
    while not attempted_urls and time.time() < deadline:
        qapp.processEvents()
        time.sleep(0.02)
    assert len(attempted_urls) >= 1
    assert any("silero" in u.lower() or "parakeet" in u.lower() or "titanet" in u.lower() for u in attempted_urls)

    # Now test uploading 01_Full_Meeting_Notes.md -> creates explanation.pdf with embedded PNG visuals
    notes_md = tmp_path / "01_Full_Meeting_Notes.md"
    notes_md.write_text(
        "# Distributed Systems Class\n\n"
        "- **Started:** 2026-12-07 10:00:00\n\n"
        "---\n\n"
        "## Complete Transcript\n\n"
        "- **[00:00] Person 1:** Today we explain Raft consensus leader election with heartbeat timers of 150 ms.\n"
        "- **[02:10] Person 2:** For example, if Node B times out after 150 ms it becomes a candidate and requests votes.\n"
        "- **[04:45] Person 1:** Second topic is log replication so committed entries survive up to one node failure cleanly.\n",
        encoding="utf-8",
    )
    rec = ctrl.create_from_notes_markdown(notes_md)
    assert rec.summary_path == rec.highlights_path == ""
    assert not (Path(rec.folder_path) / "02_Meeting_Summary.md").exists()
    assert not (Path(rec.folder_path) / "03_Important_Points_And_Todos.md").exists()
    assert rec.explanation_path.endswith("explanation.pdf") and Path(rec.explanation_path).exists()
    text = pdf_text(rec.explanation_path).lower()
    assert "raft" in text and "replication" in text
    assert (Path(rec.folder_path) / "diagrams" / "topic_1.png").exists()
    ctrl.shutdown()


def test_messy_power_query_pipeline_stt_repair_actions_and_docx_tables(tmp_path: Path, qapp) -> None:
    """Validates messy STT repair, no generic titles, demo vs decision vs genuine action separation, and DOCX XML tables/media."""
    import xml.etree.ElementTree as ET
    import zipfile
    from PySide6.QtGui import QImage

    storage = MeetingStorage()
    summarizer = SummarizerService(ModelManager(models_root=tmp_path))
    settings = EchoNoteSettings(
        custom_meetings_root=str(tmp_path),
        llm_backend=LlmBackendMode.OFFLINE_ML,
    )

    notes_md = tmp_path / "messy_power_query.md"
    raw_content = (
        "# Analytics Data Prep Workshop\n\n"
        "- **Started:** 2026-12-07 09:00:00\n\n"
        "---\n\n"
        "## Complete Transcript\n\n"
        "- **[00:00] Person 1:** Um okay so can you see my screen? Uh today we look at for query and how applied steps work.\n"
        "- **[00:45] Person 1:** Every transformation stays in applied steps. Every transformation stays in applied steps.\n"
        "- **[01:15] Person 1:** I'll show you how to open the advanced header and inspect the M query script.\n"
        "- **[01:50] Person 1:** I'll remove this column and let me click Group I to aggregate sales by Category.\n"
        "- **[02:30] Person 2:** Suppose Apple costs 10 in Fruit, Banana costs 20 in Fruit, and Carrot costs 15 in Veg. Group By gives Fruit count 2 sum 30 and Veg count 1 sum 15.\n"
        "- **[03:10] Person 1:** You can also check the power value function later if needed.\n"
        "- **[03:45] Person 1:** Rule: never delete applied steps referenced downstream without updating dependent formulas.\n"
        "- **[04:10] Person 1:** We agreed to freeze schema changes by Friday.\n"
        "- **[04:30] Person 2:** Rahul will audit the gateway credentials before Wednesday.\n"
    )
    notes_md.write_text(raw_content, encoding="utf-8")

    ctrl = EchoNoteController(storage=storage)
    settings.outputs = ["full", "summary", "tasks", "explanation"]
    ctrl.settings = settings
    ctrl.load_saved_asr_async = lambda: None  # type: ignore[method-assign]
    rec = ctrl.create_from_notes_markdown(notes_md)

    # Original file MUST remain completely unmutated
    assert notes_md.read_text(encoding="utf-8") == raw_content

    import json
    meta = json.loads((Path(rec.folder_path) / "meeting_meta.json").read_text(encoding="utf-8"))
    an_raw = meta["analysis"]
    repairs_joined = " ".join(an_raw.get("stt_repairs", [])).lower()
    uncertain_joined = " ".join(an_raw.get("uncertain_interpretations", [])).lower()
    assert "power query" in repairs_joined
    assert "advanced editor" in repairs_joined
    assert "group by" in repairs_joined
    assert "power value function" in uncertain_joined

    # Never emit banned generic topic headings
    banned = {"data", "step", "column", "table", "change", "data sales"}
    topics_low = [t.strip().lower() for t in an_raw.get("topics_discussed", [])]
    assert topics_low and all(t not in banned for t in topics_low)
    assert any("power query" in t or "applied steps" in t or "group by" in t for t in topics_low)

    # Presenter UI narration & pure decisions must NOT be misclassified as action items
    hl_text = Path(rec.highlights_path).read_text(encoding="utf-8")
    hl_low = hl_text.lower()
    assert "i'll show you" not in hl_low
    assert "i'll remove this column" not in hl_low
    assert "let me click" not in hl_low
    assert "audit the gateway credentials" in hl_low

    actions_section = hl_text.split("## Things To Do (Action Items)", 1)[-1]
    assert "freeze schema changes" not in actions_section.lower()
    sum_text = Path(rec.summary_path).read_text(encoding="utf-8").lower()
    assert "freeze schema changes" in sum_text

    # Inspect generated explanation.pdf OOXML + embedded media
    docx_path = Path(rec.explanation_path)
    assert docx_path.exists()
    text = pdf_text(docx_path)
    assert all(term in text.lower() for term in ["topics covered", "fruit", "30", "45"])
    assert docx_path.read_bytes().count(b"/Subtype /Image") >= 2
    ctrl.shutdown()


def test_domain_agnostic_clinical_vs_code_gating_presets_and_diagram_retry(tmp_path: Path, qapp) -> None:
    """Verifies domain-agnostic Healthcare triage (no code), Software API (code + Consolas), presets, DiagramSpec retry, and UI controls."""
    import zipfile
    from echonote.diagram_generator import _render_topic_png_with_retry, generate_topic_visuals, validate_png_file
    from echonote.docx_exporter import write_explanation_docx
    from echonote.educational_pipeline import validate_and_repair_analysis
    from echonote.models import (
        DiagramSpec,
        DocGenOptions,
        DocxStylePreset,
        ExplanationDepth,
        MeetingAnalysis,
        TopicExplanation,
    )
    from echonote.ui.doc_options_dialog import DocOptionsDialog
    from echonote.ui.main_window import EchoNoteMainWindow

    storage = MeetingStorage()
    summarizer = SummarizerService(ModelManager(models_root=tmp_path))
    now = datetime(2026, 12, 7, 14, 0, 0)

    # 1) Healthcare / Clinical triage domain -> NO code blocks hallucinated!
    clin_segs = [
        TranscriptSegment(
            timestamp=now.isoformat(),
            source="system",
            speaker_id="spk_1",
            speaker_label="Dr. Nair",
            offset_seconds=0.0,
            text="In emergency triage, NEWS2 vital signs scoring flags sepsis risk early based on respiratory rate, SpO2, temperature, and systolic blood pressure.",
        ),
        TranscriptSegment(
            timestamp=(now + timedelta(seconds=60)).isoformat(),
            source="system",
            speaker_id="spk_2",
            speaker_label="Nurse Sam",
            offset_seconds=60.0,
            text="If score reaches 7 or higher, immediately escalate to critical care within 10 minutes; scores 1 to 4 stay on hourly ward monitoring.",
        ),
    ]
    clin_opts = DocGenOptions(
        style=DocxStylePreset.VISUAL_GUIDE,
        depth=ExplanationDepth.INTERMEDIATE,
        include_code=True,
    )
    clin_an = summarizer.analyze(
        clin_segs,
        EchoNoteSettings(custom_meetings_root=str(tmp_path), llm_backend=LlmBackendMode.OFFLINE_ML),
        title_hint="Emergency Triage & NEWS2 Escalation",
        doc_options=clin_opts,
    )
    assert clin_an.code_relevant is False
    assert all(not te.code_examples for te in clin_an.topic_explanations)
    assert "sepsis" in " ".join(clin_an.topics_discussed).lower() or "triage" in " ".join(clin_an.topics_discussed).lower()

    clin_rec = storage.save_final_meeting(
        draft_folder=None,
        started_at=now,
        ended_at=now + timedelta(minutes=3),
        segments=clin_segs,
        analysis=clin_an,
        custom_root=str(tmp_path),
        doc_options=clin_opts,
    )
    assert "Illustrative Python" not in pdf_text(clin_rec.explanation_path)

    # Executive Summary preset omits heavy visuals/glossary/exercises cleanly
    exec_docx = tmp_path / "exec_summary.docx"
    write_explanation_docx(
        exec_docx,
        title="Executive Triage Brief",
        overview=clin_an.executive_summary,
        analysis=clin_an,
        topic_images=[],
        options=DocGenOptions(style=DocxStylePreset.EXECUTIVE_SUMMARY),
    )
    with zipfile.ZipFile(exec_docx, "r") as zf:
        assert not any(n.startswith("word/media/") for n in zf.namelist())
        assert "Practice Exercises" not in zf.read("word/document.xml").decode("utf-8")

    # 2) Software REST API domain -> codeRelevant=True + TECHNICAL_GUIDE emits Consolas code card
    api_segs = [
        TranscriptSegment(
            timestamp=now.isoformat(),
            source="system",
            speaker_id="spk_1",
            speaker_label="Lead Dev",
            offset_seconds=0.0,
            text="Our FastAPI REST endpoint validates the Python request payload schema using Pydantic, runs SQL query filtering, and returns HTTP 422 on invalid JSON.",
        ),
    ]
    tech_opts = DocGenOptions(
        style=DocxStylePreset.TECHNICAL_GUIDE,
        depth=ExplanationDepth.ADVANCED,
        include_code=True,
    )
    api_an = summarizer.analyze(
        api_segs,
        EchoNoteSettings(custom_meetings_root=str(tmp_path), llm_backend=LlmBackendMode.OFFLINE_ML),
        title_hint="FastAPI Schema Validation",
        doc_options=tech_opts,
    )
    assert api_an.code_relevant is True
    assert any(te.code_examples for te in api_an.topic_explanations)
    api_rec = storage.save_final_meeting(
        draft_folder=None,
        started_at=now,
        ended_at=now + timedelta(minutes=2),
        segments=api_segs,
        analysis=api_an,
        custom_root=str(tmp_path),
        doc_options=tech_opts,
    )
    assert "python" in pdf_text(api_rec.explanation_path).lower()

    # 3) Multi-format DiagramSpec + retry fallback + 'none' skipping
    diag_dir = tmp_path / "diag_formats"
    diag_dir.mkdir(parents=True, exist_ok=True)
    for fmt in ("decision_tree", "architecture", "comparison", "hierarchy", "chart"):
        te = TopicExplanation(
            topic=f"Sample {fmt}",
            timestamp_range="00:00",
            simple_meaning="Clear breakdown of the core mechanism.",
            how_speaker_explained="Follows structured transition paths.",
            real_example="Concrete validation case.",
            diagram_spec=DiagramSpec(diagram_type=fmt, title=f"Sample {fmt}"),
        )
        out_p = diag_dir / f"{fmt}.png"
        assert _render_topic_png_with_retry(out_p, te, 0)
        assert validate_png_file(out_p)

    skipped = generate_topic_visuals(
        diag_dir,
        "Skipped",
        [TopicExplanation("Plain Rule", "00:00", "In simple words, keep rules clear.", "Follow checklist.", "Example check.", diagram_spec=DiagramSpec(diagram_type="none"))],
        fetch_web_images=False,
    )
    assert skipped and skipped[0][1] == ""

    # 4) Stage 5 repair strips banned generic headings & filters empty action noise
    dirty = MeetingAnalysis(
        meeting_title="Repair Check",
        folder_slug="repair_check",
        executive_summary="Summary text.",
        topics_discussed=["Data", "Step", "Connection Pooling"],
        decisions_made=[],
        important_points=[],
        action_items=["No explicit action items identified."],
        risks_and_blockers=[],
        engine_used="test",
    )
    repaired = validate_and_repair_analysis(dirty, DocGenOptions())
    assert "Data" not in repaired.topics_discussed and "Step" not in repaired.topics_discussed
    assert "Connection Pooling" in repaired.topics_discussed

    # 5) UI Customization: DocOptionsDialog, ModelsPage customization card, ListenerPage PROCESSING state
    dlg = DocOptionsDialog(DocGenOptions())
    dlg.cmb_style.setCurrentIndex(list(DocxStylePreset).index(DocxStylePreset.TECHNICAL_GUIDE))
    dlg.cmb_depth.setCurrentIndex(list(ExplanationDepth).index(ExplanationDepth.ADVANCED))
    dlg.sw_exercises.setChecked(False)
    chosen = dlg.selected_options()
    assert chosen.style == DocxStylePreset.TECHNICAL_GUIDE
    assert chosen.depth == ExplanationDepth.ADVANCED
    assert chosen.include_exercises is False

    ctrl = EchoNoteController(storage=storage)
    ctrl.settings = EchoNoteSettings(custom_meetings_root=str(tmp_path), llm_backend=LlmBackendMode.OFFLINE_ML)
    ctrl.load_saved_asr_async = lambda: None  # type: ignore[method-assign]
    win = EchoNoteMainWindow(ctrl)
    win.models_page.sw_doc_glossary.setChecked(False)
    qapp.processEvents()
    assert ctrl.settings.doc_include_glossary is False

    ctrl.status = ListenerStatus.PROCESSING
    ctrl.status_banner = "Stage 4: Generating explanations..."
    win.listener_page.refresh()
    assert win.listener_page.level_bar.maximum() == 0
    assert "Stage 4" in win.listener_page.status_sub.text()
    ctrl.status = ListenerStatus.IDLE
    win.listener_page.refresh()
    assert win.listener_page.level_bar.maximum() == 100
    win.quit_app()


def test_compact_transcript_topic_separation_mixed_decision_action_and_crisp_offscreen_glyphs(
    tmp_path: Path, qapp
) -> None:
    """Regressions: no 'Count Total' collapse, mixed decision+Ananya split, no raw framing in meanings, powerquery fence, and real Qt glyph pixels."""
    import json
    import zipfile
    from PySide6.QtGui import QColor, QFontDatabase, QImage
    from echonote.diagram_generator import _register_qt_fonts

    storage = MeetingStorage()
    summarizer = SummarizerService(ModelManager(models_root=tmp_path))
    settings = EchoNoteSettings(
        custom_meetings_root=str(tmp_path),
        llm_backend=LlmBackendMode.OFFLINE_ML,
    )

    notes_md = tmp_path / "compact_pq_audit.md"
    notes_md.write_text(
        "# Power Query Data Prep Session\n\n"
        "## Complete Transcript\n\n"
        "- **[00:00] Person 1:** Today we are looking at for query and applied steps so data cleans stay repeatable without losing original Excel files.\n"
        "- **[00:40] Person 1:** I'll show you how to open the advanced header and inspect the M script.\n"
        "- **[01:15] Person 2:** In Group I, aggregations count total sales per category: Apple 10 Fruit, Banana 20 Fruit, Carrot 15 Veg gives Fruit sum 30 and Veg sum 15.\n"
        "- **[01:55] Person 1:** We agreed to freeze schema contracts by Friday, and Ananya will validate refresh credentials before Thursday.\n",
        encoding="utf-8",
    )

    ctrl = EchoNoteController(storage=storage)
    ctrl.settings = settings
    ctrl.load_saved_asr_async = lambda: None  # type: ignore[method-assign]
    rec = ctrl.create_from_notes_markdown(notes_md)
    ctrl.shutdown()

    meta = json.loads((Path(rec.folder_path) / "meeting_meta.json").read_text(encoding="utf-8"))
    an = meta["analysis"]

    topics_low = [t.strip().lower() for t in an.get("topics_discussed", [])]
    assert len(topics_low) >= 2
    assert "count total" not in topics_low
    assert any("power query" in t or "applied steps" in t for t in topics_low)
    assert any("group by" in t or "aggregat" in t for t in topics_low)

    # Pure decision separated from Ananya's action item
    dec_low = " | ".join(an.get("decisions_made", [])).lower()
    assert "freeze schema contracts by friday" in dec_low
    assert "ananya" not in dec_low

    action_entries = an.get("action_item_entries", [])
    assert any(
        e.get("owner") == "Ananya"
        and "validate refresh credentials before thursday" in e.get("task", "").lower()
        for e in action_entries
    ), f"Expected Ananya action item entry, got: {action_entries}"

    # Simple Meaning / How It Works must be clean standalone explanations (no transcript/decision leakage)
    for te in an.get("topic_explanations", []):
        joined_body = f"{te.get('simple_meaning', '')} {te.get('how_speaker_explained', '')}".lower()
        assert "today we are looking at" not in joined_body
        assert "i'll show you" not in joined_body
        assert "freeze schema contracts" not in joined_body
        assert "ananya" not in joined_body

    exp_md = (Path(rec.folder_path) / "explaination.md").read_text(encoding="utf-8")
    assert "```powerquery" in exp_md
    assert "```power\n" not in exp_md and "```power\r\n" not in exp_md

    # Verify Qt offscreen font registration & actual rendered glyph pixels (no white tofu box / empty canvas)
    fam = _register_qt_fonts()
    assert fam and QFontDatabase.families()
    assert Path(rec.explanation_path).read_bytes().count(b"/Subtype /Image") >= 2
    img_path = Path(rec.folder_path) / "diagrams/topic_1.png"
    qi = QImage(str(img_path))
    assert not qi.isNull() and qi.width() >= 1200 and qi.height() >= 680
    # Header title region (x=28..700, y=38..84): count bright glyph pixels on indigo banner
    bright_header_pixels = 0
    bright_x_cols: set[int] = set()
    for y in range(40, 84, 2):
        for x in range(28, 700, 2):
            c = QColor(qi.pixel(x, y))
            if c.red() >= 220 and c.green() >= 220 and c.blue() >= 220:
                bright_header_pixels += 1
                bright_x_cols.add(x)
    assert bright_header_pixels >= 80 and len(bright_x_cols) >= 25


@pytest.fixture(scope="session")
def qapp():
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    from PySide6.QtWidgets import QApplication

    app = QApplication.instance()
    if app is None:
        app = QApplication(["echonote-test", "-platform", "offscreen"])
    return app

def test_long_live_transcript_updates_without_rebuilding_rows(qapp, tmp_path):
    from echonote.ui.speaker_widgets import LiveTranscriptView
    from PySide6.QtCore import QObject
    view = LiveTranscriptView(None)
    segments = [TranscriptSegment("2026-12-08T12:00:00", "system", f"Turn {n}", offset_seconds=n)
                for n in range(1000)]
    view.set_segments(segments)
    before = len(view.findChildren(QObject))
    for n in range(1000, 1200):
        segments.append(TranscriptSegment("2026-12-08T12:00:00", "system", f"Turn {n}", offset_seconds=n))
        view.set_segments(segments)
    qapp.processEvents()
    assert view.model().rowCount() == 1200
    assert "Turn 1199" in view.model().data(view.model().index(1199))
    assert len(view.findChildren(QObject)) <= before + 4
    storage = MeetingStorage()
    now = datetime.now()
    for batch in (segments[:456], segments[456:]):
        storage.write_incremental_notes(tmp_path, now, batch, append=True)
    text = (tmp_path / "01_Full_Meeting_Notes.md").read_text(encoding="utf8")
    assert text.count("## Chronological Transcript") == 1
    assert text.count("- **[") == len(segments)
    view.close()


def test_caption_tracks_keep_timestamps_and_reject_partial_tracks():
    from echonote.media_extractor import caption_turns
    events = {"events": [{"tStartMs": n * 1000, "dDurationMs": 1000,
                          "segs": [{"utf8": "A concept"}]} for n in range(10)]}
    assert caption_turns(events, 10) == [(float(i), "A concept") for i in range(10)]
    assert caption_turns(events, 100) == []

def test_contextual_full_notes_repair_keeps_originals_and_topic_boundaries():
    from echonote.educational_pipeline import correct_transcript_turns
    from echonote.models import TranscriptSegment

    lines = [
        "The Kubernetes cluster contains three pods.",
        "we didn 't run kube control on 17 pods",
        "Use `kube control` verbatim.",
        "Pause.",
        "Next subject.",
        "This is for query purposes only.",
        "Open the tool named PowerShell.",
        "we use PowerShel here",
    ]
    raw = [TranscriptSegment("2026-12-08", "system", line, offset_seconds=i) for i, line in enumerate(lines)]
    result = correct_transcript_turns(raw, {"PowerShel": "PowerShell", "17": "70"})
    assert result[1].text == "We didn't run kubectl on 17 pods."
    assert result[1].original_text == lines[1]
    assert result[2].text == lines[2]
    assert result[5].text == lines[5]
    assert result[7].text == "We use PowerShell here."
    assert [s.text for s in raw] == lines
    assert [s.segment_id for s in result] == [s.segment_id for s in raw]
    assert [s.offset_seconds for s in result] == list(range(len(lines)))
    assert correct_transcript_turns(result) == result

@pytest.mark.parametrize("unfinished", [True, False])
def test_retry_capture_and_export_keeps_one_meeting(tmp_path, monkeypatch, qapp, unfinished):
    from unittest.mock import Mock
    import echonote.storage as storage

    ctrl = EchoNoteController(auto_download_missing=False)
    ctrl.settings = EchoNoteSettings(custom_meetings_root=str(tmp_path),
                                    llm_backend=LlmBackendMode.OFFLINE_ML,
                                    save_audio_backup=False, outputs=["full", "explanation"])
    monkeypatch.setattr(ctrl, "asr", Mock(is_ready=True))
    monkeypatch.setattr(ctrl.capture, "start", Mock(side_effect=[False, True]))
    try:
        ctrl.start_listening()
        assert ctrl.retry_label == "Retry audio capture"
        assert not list(tmp_path.iterdir())
        ctrl.retry_failed()
        assert ctrl.status == ListenerStatus.LISTENING
        ctrl.asr.flush_all.return_value = []
        ctrl.asr.get_detected_speakers.return_value = {}
        ctrl.settings.enable_speaker_diarization = False
        ctrl.segments.append(TranscriptSegment(datetime.now().isoformat(), "system",
            "Query folding sends supported transformations to the database."))
        analyze = Mock(wraps=ctrl.summarizer._nlp.analyze)
        def offline(segments, settings, **kwargs):
            result = analyze(segments, doc_options=kwargs["doc_options"])
            if unfinished and analyze.call_count == 1:
                result.unfinished_lessons = ["Missing lesson"]
                failed.set()
            return result
        monkeypatch.setattr(ctrl.summarizer, "analyze", offline)
        monkeypatch.setattr(storage, "generate_topic_visuals", lambda **kw: [])
        from threading import Event
        failed = Event()
        def interrupt(*args):
            failed.set()
            raise PermissionError("PDF locked")
        monkeypatch.setattr(storage, "render_pdf", interrupt)
        ctrl.stop_and_save_async()
        assert failed.wait(6), (ctrl.background_message, ctrl.status_banner)
        ctrl._generation_pool.submit(lambda: None).result(timeout=15)
        assert ctrl.retry_label.startswith("Retry:")
        if unfinished:
            assert "still needs lessons" in ctrl.background_message
            ctrl.retry_failed().result(timeout=30)
            assert "PDF locked" in ctrl.background_message
        def export(path, *args):
            path.write_bytes(b"completed export")
        monkeypatch.setattr(storage, "render_pdf", export)
        monkeypatch.setattr(storage, "inspect_pdf", lambda path, blocks: None)
        ctrl.retry_failed().result(timeout=30)
        assert not ctrl.retry_label, ctrl.background_message
        assert analyze.call_count == (2 if unfinished else 1)
        assert len(list(tmp_path.glob("*/explanation.pdf"))) == 1
        assert len([p for p in tmp_path.iterdir() if p.is_dir()]) == 1
    finally:
        ctrl.shutdown()
