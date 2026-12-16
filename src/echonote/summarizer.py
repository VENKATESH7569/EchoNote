from __future__ import annotations

from .diagnostics import failure, log

from concurrent.futures import CancelledError
from dataclasses import replace
from functools import lru_cache
from hashlib import sha256
from threading import Lock
from pathlib import Path
import sys
from typing import Callable

import requests

from .educational_pipeline import correct_transcript_turns, run_offline_5stage_pipeline
from .guide_adapter import reviewed_analysis
from .learning_guide import GuideError, InvalidModelResponse
from .local_llm import LocalLlamaServer
from .model_manager import LLM_PRESETS, ModelManager
from .models import (
    AppMode, DocGenOptions, DocxStylePreset, EchoNoteSettings, LlmBackendMode, LocalLlmPreset,
    MeetingAnalysis, TranscriptSegment,
)
from .security import validate_ollama_base_url


class NlpSummarizer:
    """Offline ML/NLP analyzer backed by the domain-agnostic 5-stage educational pipeline."""

    def analyze(
        self,
        segments: list[TranscriptSegment],
        video_mode: bool = False,
        title_hint: str = "",
        doc_options: DocGenOptions | None = None,
        on_stage_progress: Callable[[str], None] | None = None,
    ) -> MeetingAnalysis:
        return run_offline_5stage_pipeline(
            segments,
            video_mode=video_mode,
            title_hint=title_hint,
            doc_options=doc_options,
            on_stage_progress=on_stage_progress,
        )


class SummarizerService:
    """Orchestrates Multi-Stage AI Understanding, STT Repair, Topic Synthesis & Validation across LLM & Offline ML backends."""

    def __init__(self, model_manager: ModelManager | None = None) -> None:
        self._nlp = NlpSummarizer()
        self._model_manager = model_manager or ModelManager()
        self._local_llm = LocalLlamaServer()
        # Retain successful local passes for retries during this application session.
        self._local_checkpoints = lru_cache(maxsize=2)(lambda source_hash, engine: {})


    def shutdown(self) -> None:
        self._local_checkpoints.cache_clear()
        self._local_llm.stop()

    @staticmethod
    def fetch_ollama_models(base_url: str) -> list[str]:
        try:
            safe_url = validate_ollama_base_url(base_url)
            r = requests.get(f"{safe_url}/api/tags", timeout=3, verify=True)
            if not r.ok:
                return []
            return [m.get("name", "") for m in r.json().get("models", []) if m.get("name")]
        except Exception:
            return []

    def analyze(
        self,
        segments: list[TranscriptSegment],
        settings: EchoNoteSettings,
        title_hint: str = "",
        video_mode: bool | None = None,
        doc_options: DocGenOptions | None = None,
        source_markdown: str | None = None,
        require_review: bool = False,
        prefer_local_review: bool = False,
        on_stage_progress: Callable[[str], None] | None = None,
    ) -> MeetingAnalysis:
        is_video = (settings.note_mode == AppMode.VIDEO) if video_mode is None else video_mode
        opts = (doc_options or settings.build_doc_options()).with_preset_defaults()

        check_cancel = getattr(on_stage_progress, "check_cancel", None)

        def emit_stage(msg: str) -> None:
            if on_stage_progress is not None:
                try:
                    on_stage_progress(msg)
                except CancelledError:
                    raise
                except Exception:
                    pass

        if "explanation" not in settings.outputs:
            if {"summary", "tasks"}.intersection(settings.outputs):
                return self._nlp.analyze(segments, video_mode=is_video, title_hint=title_hint, doc_options=opts)
            title = title_hint or ("Video Notes" if is_video else "Meeting Notes")
            return MeetingAnalysis(title, "Transcript", "", [], [], [], [], [], "Transcript only")

        explanation_only_import = bool(source_markdown) and set(settings.outputs) == {"explanation"}
        corrected = correct_transcript_turns(segments)
        if any(before is not after for before, after in zip(segments, corrected)):
            source_markdown = None
        if is_video:
            lines = [f"[{s.clock_str}] {s.text.strip()}" for s in corrected if s.text.strip()]
        else:
            lines = [
                f"[{s.clock_str}] {s.speaker_label}: {s.text.strip()}"
                for s in corrected
                if s.text.strip()
            ]
        transcript = "\n".join(lines)
        if not transcript.strip() or (settings.llm_backend == LlmBackendMode.OFFLINE_ML and not (require_review or prefer_local_review)):
            return self._nlp.analyze(
                segments,
                video_mode=is_video,
                title_hint=title_hint,
                doc_options=opts,
                on_stage_progress=emit_stage,
            )

        backends: list[tuple[str, Callable[[str, str], str | None]]] = []

        def add_local_gguf() -> None:
            srv = self._model_manager.resolve_llama_server()
            if not srv:
                return
            gguf = self._model_manager.resolve_llm_model(settings.local_llm_preset)
            chosen_preset = settings.local_llm_preset
            if not gguf and not (require_review and settings.llm_backend == LlmBackendMode.ON_DEVICE_LLM):
                for p in LocalLlmPreset:
                    gguf = self._model_manager.resolve_llm_model(p)
                    if gguf:
                        chosen_preset = p
                        break
            if gguf:
                spec_name = LLM_PRESETS[chosen_preset].display_name
                def local_completion(system, user):
                    return self._local_llm.complete(srv, gguf, system, user, **({"check_cancel": check_cancel} if check_cancel else {}))
                local_completion.timed_chapter = lambda system, user, check: self._local_llm.complete(
                    srv, gguf, system, user, check_cancel=check)
                if chosen_preset == LocalLlmPreset.QWEN3_4B:
                    planner = self._model_manager.resolve_llm_model(LocalLlmPreset.QWEN25_15B)
                    if planner:
                        local_completion.plan_topics = lambda system, user: self._local_llm.complete(
                            srv, planner, system, user, **({"check_cancel": check_cancel} if check_cancel else {}))
                        local_completion.timed_chapter = lambda system, user, check: self._local_llm.complete(
                            srv, planner, system, user, check_cancel=check)
                        local_completion.chapter_engine = LLM_PRESETS[LocalLlmPreset.QWEN25_15B].display_name
                if chosen_preset == LocalLlmPreset.NEMOTRON_BOLT_E4B:
                    planner = self._model_manager.resolve_llm_model(LocalLlmPreset.QWEN25_15B)
                    if planner:
                        local_completion.classify_chapter = lambda system, user, check: self._local_llm.complete(
                            srv, planner, system, user, check_cancel=check)
                        local_completion.plan_topics = lambda system, user: local_completion.classify_chapter(
                            system, user, check_cancel)
                        # Keep the compact model resident through selection and first draft.
                        local_completion.timed_chapter = local_completion.classify_chapter
                        reviewer = self._model_manager.resolve_llm_model(LocalLlmPreset.QWEN3_4B) or planner
                        local_completion.review_chapter = lambda system, user, check: self._local_llm.complete(
                            srv, reviewer, system, user, check_cancel=check)
                        local_completion.chapter_engine = f'{Path(planner).stem} writing / {Path(reviewer).stem} review'
                models = [Path(gguf)]
                if hasattr(local_completion, "plan_topics") or hasattr(local_completion, "classify_chapter"):
                    models.append(Path(planner))
                if hasattr(local_completion, "review_chapter") and reviewer != planner:
                    models.append(Path(reviewer))
                local_completion.weights_id = repr([(str(p), p.stat().st_size, p.stat().st_mtime_ns)
                                                    for p in models if p.is_file()])
                backends.append((f"On-Device {spec_name}", local_completion))

        def add_nvidia_nim() -> None:
            key = settings.nvidia_api_key.strip()
            if not key:
                return
            model = settings.nvidia_model.strip() or "nvidia/nemotron-3-ultra-550b-a55b"
            if model == "nvidia/llama-3.3-nemotron-super-49b-v1.5":
                model = "nvidia/nemotron-3-ultra-550b-a55b"
            backends.append((
                f"NVIDIA NIM ({model.split('/')[-1]})",
                lambda sys, usr, k=key, m=model: self._call_nvidia_nim(k, m, sys, usr),
            ))

        if settings.llm_backend in (LlmBackendMode.ON_DEVICE_LLM, LlmBackendMode.OFFLINE_ML):
            add_local_gguf()
        elif settings.llm_backend == LlmBackendMode.NVIDIA_NIM:
            add_nvidia_nim()
        else:
            if settings.llm_backend in (LlmBackendMode.AUTO, LlmBackendMode.OLLAMA):
                models = self.fetch_ollama_models(settings.ollama_url)
                if models:
                    model = settings.ollama_model if settings.ollama_model in models else models[0]
                    backends.append((
                        f"Ollama ({model})",
                        lambda sys, usr, m=model: self._call_ollama(settings.ollama_url, m, sys, usr),
                    ))
            if settings.llm_backend == LlmBackendMode.AUTO:
                add_local_gguf()
            if settings.llm_backend == LlmBackendMode.GEMINI_FREE and settings.gemini_api_key.strip():
                backends.append((
                    f"Gemini ({settings.gemini_model})",
                    lambda sys, usr: self._call_gemini(settings.gemini_api_key.strip(), settings.gemini_model, sys, usr),
                ))
            if settings.llm_backend == LlmBackendMode.GROQ_FREE and settings.groq_api_key.strip():
                backends.append((
                    f"Groq ({settings.groq_model})",
                    lambda sys, usr: self._call_groq(settings.groq_api_key.strip(), settings.groq_model, sys, usr),
                ))

        calls = 0
        budget_lock = Lock()

        def budgeted(backend):
            def invoke(system, user):
                nonlocal calls
                if check_cancel:
                    check_cancel()
                with budget_lock:
                    if calls >= settings.guide_request_limit:
                        raise GuideError("Guide request limit reached. Increase the guide request limit to continue.")
                    calls += 1
                system.token_limit = settings.guide_token_limit
                return backend(system, user)
            invoke.attempts = settings.guide_retry_limit
            return invoke

        failures = []
        for label, fn in backends:
            try:
                source = source_markdown or transcript
                raw = fn
                fn = budgeted(raw)
                if hasattr(raw, "plan_topics"):
                    fn.plan_topics = budgeted(raw.plan_topics)
                if label.startswith("On-Device "):
                    weights_id = getattr(raw, "weights_id", "")
                    fn.checked_responses = self._local_checkpoints(sha256(source.encode()).digest(), (label, weights_id))
                    if sys.platform == "win32" and getattr(raw, "weights_id", ""):
                        from .guide_checkpoints import GuideCheckpoints
                        from .models import default_data_root
                        namespace = sha256(source.encode() + raw.weights_id.encode()).digest()
                        fn.disk_stages = GuideCheckpoints(default_data_root() / "cache", namespace)
                    # A single installed GGUF can perform both logical roles.
                    if not hasattr(fn, "plan_topics"):
                        fn.plan_topics = fn
                    fn.plan_topics.disk_stages = getattr(fn, "disk_stages", None)
                    fn.plan_topics.checked_responses = fn.checked_responses
                    fn.plan_topics.local_planner = True
                    from .query_study import is_queue_class, is_photography_class
                    if ((len(transcript) >= 24000 or explanation_only_import or is_queue_class(transcript) or is_photography_class(transcript)) and opts.style in
                            (DocxStylePreset.COMPLETE, DocxStylePreset.VISUAL_GUIDE, DocxStylePreset.TECHNICAL_GUIDE)):
                        from .long_recording import teach_recording
                        indexed = run_offline_5stage_pipeline(corrected, video_mode=is_video, title_hint=title_hint,
                            doc_options=replace(opts, include_source_refs=True), on_stage_progress=emit_stage,
                            max_topics=(min(8, max(2, (len(transcript.split()) + 199) // 200))
                                        if len(transcript) < 24000 else
                                        min(12, max(8, (len(transcript.split()) + 899) // 900))))
                        return teach_recording(indexed, opts, settings, getattr(raw, "chapter_engine", label), raw.timed_chapter,
                                               emit_stage, check_cancel, getattr(fn, "disk_stages", None), transcript=transcript,
                                               classify=getattr(raw, "classify_chapter", None),
                                               review=getattr(raw, "review_chapter", raw.timed_chapter),
                                               revise=getattr(raw, "review_chapter", raw.timed_chapter))
                return reviewed_analysis(source, opts, label, fn, emit_stage)
            except (GuideError, TimeoutError) as exc:
                failure("analysis", exc)
                failures.append(exc)
        if (settings.llm_backend == LlmBackendMode.AUTO and not require_review and failures
                and all(isinstance(error, (InvalidModelResponse, TimeoutError)) for error in failures)):
            log.info("analysis.offline_fallback")
            emit_stage("Generating offline notes from the transcript after AI validation failed")
            return self._nlp.analyze(segments, video_mode=is_video, title_hint=title_hint,
                                     doc_options=opts, on_stage_progress=emit_stage)
        if failures or require_review or settings.llm_backend in (LlmBackendMode.ON_DEVICE_LLM, LlmBackendMode.AUTO):
            raise GuideError(str(failures[-1]) if failures else
                             "Install an on-device language model or select a configured AI provider to generate lessons.")
        return self._nlp.analyze(segments, video_mode=is_video, title_hint=title_hint,
                                 doc_options=opts, on_stage_progress=emit_stage)

    @staticmethod
    def _call_ollama(url: str, model: str, sys_p: str, usr_p: str) -> str | None:
        try:
            safe_url = validate_ollama_base_url(url)
            r = requests.post(
                f"{safe_url}/api/chat",
                json={
                    "model": model,
                    "stream": False,
                    "options": {"num_predict": getattr(sys_p, "token_limit", 3072)},
                    "messages": [{"role": "system", "content": sys_p}, {"role": "user", "content": usr_p}],
                },
                timeout=90,
                verify=True,
            )
            if not r.ok:
                log.warning("provider.ollama http=%s", r.status_code)
            return r.json().get("message", {}).get("content") if r.ok else None
        except Exception as exc:
            failure("provider.ollama", exc)
            return None

    @staticmethod
    def _call_gemini(key: str, model: str, sys_p: str, usr_p: str) -> str | None:
        try:
            r = requests.post(
                f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
                headers={"x-goog-api-key": key},
                json={
                    "generationConfig": {"maxOutputTokens": getattr(sys_p, "token_limit", 3072)},
                    "systemInstruction": {"parts": [{"text": sys_p}]},
                    "contents": [{"role": "user", "parts": [{"text": usr_p}]}],
                },
                timeout=60,
                verify=True,
            )
            if not r.ok:
                log.warning("provider.gemini http=%s", r.status_code)
            cands = r.json().get("candidates", []) if r.ok else []
            return cands[0]["content"]["parts"][0]["text"] if cands else None
        except Exception as exc:
            failure("provider.gemini", exc)
            return None

    @staticmethod
    def _call_groq(key: str, model: str, sys_p: str, usr_p: str) -> str | None:
        try:
            r = requests.post(
                "https://api.groq.com/openai/v1/chat/completions",
                headers={"Authorization": f"Bearer {key}"},
                json={
                    "model": model,
                    "temperature": 0.25,
                    "max_tokens": getattr(sys_p, "token_limit", 3072),
                    "messages": [{"role": "system", "content": sys_p}, {"role": "user", "content": usr_p}],
                },
                timeout=60,
                verify=True,
            )
            if not r.ok:
                log.warning("provider.groq http=%s", r.status_code)
            choices = r.json().get("choices", []) if r.ok else []
            return choices[0]["message"]["content"] if choices else None
        except Exception as exc:
            failure("provider.groq", exc)
            return None

    @staticmethod
    def _call_nvidia_nim(key: str, model: str, sys_p: str, usr_p: str) -> str | None:
        try:
            r = requests.post(
                "https://integrate.api.nvidia.com/v1/chat/completions",
                headers={"Authorization": f"Bearer {key}"},
                json={
                    "model": model,
                    "temperature": 0.25,
                    "max_tokens": getattr(sys_p, "token_limit", 2048),
                    "messages": [
                        {"role": "system", "content": sys_p},
                        {"role": "user", "content": usr_p},
                    ],
                },
                timeout=90,
                verify=True,
            )
            if not r.ok:
                log.warning("provider.nvidia_nim http=%s", r.status_code)
            choices = r.json().get("choices", []) if r.ok else []
            return choices[0]["message"]["content"] if choices else None
        except Exception as exc:
            failure("provider.nvidia_nim", exc)
            return None
