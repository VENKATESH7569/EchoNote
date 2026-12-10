from __future__ import annotations

import hashlib
import os
import shutil
import sys
from dataclasses import dataclass
from enum import Enum
from pathlib import Path
from typing import Callable

import requests

from .models import AsrPreset, LocalLlmPreset, default_data_root
from .security import (
    safe_extract_tar,
    safe_extract_zip,
    validate_https_download_url,
)


class AsrFamily(str, Enum):
    PARAKEET_TRANSDUCER = "parakeet_transducer"
    WHISPER = "whisper"
    MOONSHINE = "moonshine"


@dataclass(frozen=True)
class AsrModelSpec:
    preset: AsrPreset
    display_name: str
    subtitle: str
    size_label: str
    archive_url: str
    folder_name: str
    family: AsrFamily
    whisper_language: str = "en"


@dataclass(frozen=True)
class LocalLlmSpec:
    preset: LocalLlmPreset
    display_name: str
    subtitle: str
    size_label: str
    download_url: str
    file_name: str
    sha256: str = ""


LLAMA_CPP_SERVER_URL = (
    "https://github.com/ggml-org/llama.cpp/releases/download/b12939/"
    "llama-b12939-bin-win-cpu-x64.zip"
)

LLM_PRESETS: dict[LocalLlmPreset, LocalLlmSpec] = {
    LocalLlmPreset.NEMOTRON_BOLT_E4B: LocalLlmSpec(
        preset=LocalLlmPreset.NEMOTRON_BOLT_E4B,
        display_name="NVIDIA Nemotron 3.5 Bolt E4B",
        subtitle="Local instruction-following model for source-grounded lessons and structured output.",
        size_label="6.18 GB",
        download_url="https://huggingface.co/nvidia/NVIDIA-Nemotron-3.5-Bolt-E4B-4GB/resolve/f42033d1f1cbbb6c01610ee05d33644e7a611f49/Nemotron-3.5-Bolt-E4B-Q4_K_M.gguf",
        file_name="Nemotron-3.5-Bolt-E4B-Q4_K_M.gguf",
        sha256="813360d24b7a366bd376f6ad479d4064d33c00568a9ca69eee514832f31f6514",
    ),
    LocalLlmPreset.NEMOTRON_3_NANO_4B: LocalLlmSpec(
        preset=LocalLlmPreset.NEMOTRON_3_NANO_4B,
        display_name="NVIDIA Nemotron 3 Nano 4B (Offline Q4_K_M)",
        subtitle="Official NVIDIA Nemotron 3 4B GGUF (~2.64 GB) — writes beginner-friendly summaries, class explanations & key points 100% offline.",
        size_label="2.64 GB",
        download_url="https://huggingface.co/nvidia/NVIDIA-Nemotron-3-Nano-4B-GGUF/resolve/main/NVIDIA-Nemotron3-Nano-4B-Q4_K_M.gguf",
        file_name="NVIDIA-Nemotron3-Nano-4B-Q4_K_M.gguf",
    ),
    LocalLlmPreset.QWEN3_4B: LocalLlmSpec(
        preset=LocalLlmPreset.QWEN3_4B,
        display_name="Qwen3 4B Instruct 2507 (Q4_K_M)",
        subtitle="Local 4B educator with a 1.5B topic planner (3.61 GB total).",
        size_label="2.50 GB",
        download_url="https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/a06e946bb6b655725eafa393f4a9745d460374c9/Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
        file_name="Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
        sha256="3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597",
    ),
    LocalLlmPreset.QWEN25_15B: LocalLlmSpec(
        preset=LocalLlmPreset.QWEN25_15B,
        display_name="Qwen 2.5 1.5B Instruct (Q4_K_M)",
        subtitle="Fast compact 1.5B offline LLM (~1.04 GB) for concise summaries & action items.",
        size_label="1.04 GB",
        download_url="https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf",
        file_name="qwen2.5-1.5b-instruct-q4_k_m.gguf",
    ),
    LocalLlmPreset.QWEN25_05B: LocalLlmSpec(
        preset=LocalLlmPreset.QWEN25_05B,
        display_name="Qwen 2.5 0.5B Instruct (Q4_K_M)",
        subtitle="Ultra-lightweight offline LLM (~470 MB) for low-RAM devices.",
        size_label="470 MB",
        download_url="https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf",
        file_name="qwen2.5-0.5b-instruct-q4_k_m.gguf",
    ),
}


@dataclass(frozen=True)
class ResolvedAsrPaths:
    vad_model: str
    family: AsrFamily
    tokens: str
    encoder: str
    decoder: str = ""
    joiner: str = ""
    preprocessor: str = ""
    uncached_decoder: str = ""
    cached_decoder: str = ""
    merged_decoder: str = ""
    whisper_language: str = "en"
    speaker_model: str = ""


VAD_URL = (
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.int8.onnx"
)
SPEAKER_MODEL_URL = (
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/"
    "nemo_en_titanet_large.onnx"
)
SPEAKER_MODEL_FILENAME = "nemo_en_titanet_large.onnx"

ASR_PRESETS: dict[AsrPreset, AsrModelSpec] = {
    AsrPreset.PARAKEET_TDT_V2: AsrModelSpec(
        preset=AsrPreset.PARAKEET_TDT_V2,
        display_name="NVIDIA Parakeet TDT 0.6B v2 (English)",
        subtitle="English transcription with punctuation and capitalization.",
        size_label="460 MB",
        archive_url="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8.tar.bz2",
        folder_name="parakeet_tdt_06b_v2",
        family=AsrFamily.PARAKEET_TRANSDUCER,
    ),
    AsrPreset.PARAKEET_TDT_V3: AsrModelSpec(
        preset=AsrPreset.PARAKEET_TDT_V3,
        display_name="NVIDIA Parakeet TDT 0.6B v3 (25 Languages)",
        subtitle="Multilingual transcription with native punctuation.",
        size_label="465 MB",
        archive_url="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8.tar.bz2",
        folder_name="parakeet_tdt_06b_v3",
        family=AsrFamily.PARAKEET_TRANSDUCER,
    ),
    AsrPreset.WHISPER_TURBO: AsrModelSpec(
        preset=AsrPreset.WHISPER_TURBO,
        display_name="OpenAI Whisper Large-v3-Turbo (100+ Languages)",
        subtitle="Strong multilingual speech model (~538 MB) for Hindi, Telugu, Spanish & accented calls.",
        size_label="538 MB",
        archive_url="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-turbo.tar.bz2",
        folder_name="whisper_large_v3_turbo",
        family=AsrFamily.WHISPER,
        whisper_language="",
    ),
    AsrPreset.MOONSHINE_BASE_EN: AsrModelSpec(
        preset=AsrPreset.MOONSHINE_BASE_EN,
        display_name="Moonshine v2 Base EN (Fast & Light)",
        subtitle="Lightweight quantized English model (~106 MB) for fast CPU inference.",
        size_label="106 MB",
        archive_url="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-moonshine-base-en-quantized-2026-02-27.tar.bz2",
        folder_name="moonshine_base_en",
        family=AsrFamily.MOONSHINE,
    ),
    AsrPreset.MOONSHINE_TINY_EN: AsrModelSpec(
        preset=AsrPreset.MOONSHINE_TINY_EN,
        display_name="Moonshine v2 Tiny EN (Ultra-Light)",
        subtitle="Smallest & fastest offline model (~29 MB).",
        size_label="29 MB",
        archive_url="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-moonshine-tiny-en-quantized-2026-02-27.tar.bz2",
        folder_name="moonshine_tiny_en",
        family=AsrFamily.MOONSHINE,
    ),
}


class ModelManager:
    def __init__(self, models_root: Path | None = None) -> None:
        self._custom_root = models_root

    def get_models_root(self) -> Path:
        root = self._custom_root or (default_data_root() / "models")
        root.mkdir(parents=True, exist_ok=True)
        return root

    def _search_roots(self) -> list[Path]:
        roots = [self.get_models_root()]
        exe_models = Path(sys.executable).resolve().parent / "models"
        meipass_raw = getattr(sys, "_MEIPASS", "")
        meipass_models = (Path(meipass_raw) / "models") if meipass_raw else None
        temp_bench = Path(os.environ.get("TEMP", "")) / "echonote_asr_bench_models"
        appdata_flutter = (
            Path(os.environ.get("APPDATA", "")) / "com.echonote" / "echonote" / "echonote_models"
        )
        for cand in (exe_models, meipass_models, appdata_flutter, temp_bench):
            if cand is not None and cand.exists() and cand not in roots:
                roots.append(cand)
        return roots

    def resolve_speaker_model(self) -> str:
        for fname in (
            SPEAKER_MODEL_FILENAME,
            "nemo_en_titanet_small.onnx",
            "wespeaker_en_voxceleb_resnet34_LM.onnx",
        ):
            for root in self._search_roots():
                p = root / fname
                if p.exists() and p.stat().st_size > 1_000_000:
                    return str(p)
        return ""

    def ensure_speaker_model(
        self, on_progress: Callable[[float, str], None] | None = None
    ) -> str:
        for root in self._search_roots():
            p = root / SPEAKER_MODEL_FILENAME
            if p.exists() and p.stat().st_size > 1_000_000:
                return str(p)
        dest = self.get_models_root() / SPEAKER_MODEL_FILENAME
        if on_progress:
            on_progress(0.05, "Downloading NVIDIA NeMo TitaNet-Large Speaker ID model (97 MB)...")
        tmp = dest.with_suffix(".onnx.part")
        try:
            self._download_file(
                SPEAKER_MODEL_URL,
                tmp,
                lambda p: on_progress and on_progress(0.05 + p * 0.90, f"Downloading Speaker ID model ({int(p*100)}%)..."),
            )
            if dest.exists():
                dest.unlink()
            tmp.rename(dest)
            if on_progress:
                on_progress(1.0, "Speaker Diarization model ready offline!")
            return str(dest)
        finally:
            if tmp.exists():
                tmp.unlink()

    def resolve_preset(self, preset: AsrPreset) -> ResolvedAsrPaths | None:
        spec = ASR_PRESETS[preset]
        speaker_path = self.resolve_speaker_model()
        for root in self._search_roots():
            vad = root / "silero_vad.int8.onnx"
            model_dir = root / spec.folder_name
            if not vad.exists() or vad.stat().st_size < 50_000 or not model_dir.exists():
                continue
            resolved = self._resolve_in_dir(vad, model_dir, spec, speaker_path)
            if resolved is not None:
                return resolved
        return None

    def is_ready(self, preset: AsrPreset) -> bool:
        return self.resolve_preset(preset) is not None

    @staticmethod
    def _resolve_in_dir(
        vad: Path, model_dir: Path, spec: AsrModelSpec, speaker_path: str
    ) -> ResolvedAsrPaths | None:
        files = [p for p in model_dir.rglob("*") if p.is_file()]

        def find_match(pred: Callable[[str], bool]) -> str:
            for p in files:
                if pred(p.name.lower()):
                    return str(p)
            return ""

        tokens = find_match(lambda n: n.endswith("tokens.txt"))
        if not tokens:
            return None

        def is_weight(n: str) -> bool:
            return n.endswith(".onnx") or n.endswith(".ort")

        def find_preferred(part: str) -> str:
            int8 = find_match(
                lambda n: (n.endswith(".int8.onnx") or n.endswith(".int8.ort"))
                and part in n
            )
            return int8 or find_match(lambda n: is_weight(n) and part in n)

        if spec.family == AsrFamily.PARAKEET_TRANSDUCER:
            enc = find_preferred("encoder")
            dec = find_preferred("decoder")
            joi = find_preferred("joiner")
            if not (enc and dec and joi):
                return None
            return ResolvedAsrPaths(
                vad_model=str(vad),
                family=spec.family,
                tokens=tokens,
                encoder=enc,
                decoder=dec,
                joiner=joi,
                speaker_model=speaker_path,
            )

        if spec.family == AsrFamily.MOONSHINE:
            merged = find_match(lambda n: is_weight(n) and "merged" in n)
            enc = find_match(
                lambda n: is_weight(n)
                and ("encoder" in n or "encode" in n)
                and "decoder" not in n
            )
            pre = find_match(lambda n: is_weight(n) and "preprocess" in n)
            unc = find_match(lambda n: is_weight(n) and "uncached" in n)
            cac = find_match(
                lambda n: is_weight(n) and "cached" in n and "uncached" not in n
            )
            if not enc or (not merged and not (unc and cac)):
                return None
            return ResolvedAsrPaths(
                vad_model=str(vad),
                family=spec.family,
                tokens=tokens,
                encoder=enc,
                preprocessor=pre,
                uncached_decoder=unc,
                cached_decoder=cac,
                merged_decoder=merged,
                speaker_model=speaker_path,
            )

        enc = find_preferred("encoder")
        dec = find_preferred("decoder")
        if not (enc and dec):
            return None
        return ResolvedAsrPaths(
            vad_model=str(vad),
            family=spec.family,
            tokens=tokens,
            encoder=enc,
            decoder=dec,
            whisper_language=spec.whisper_language,
            speaker_model=speaker_path,
        )

    def download_preset(
        self,
        preset: AsrPreset,
        on_progress: Callable[[float, str], None] | None = None,
        include_speaker_model: bool = True,
    ) -> ResolvedAsrPaths:
        root = self.get_models_root()
        spec = ASR_PRESETS[preset]

        def report(p: float, msg: str) -> None:
            if on_progress:
                on_progress(p, msg)

        vad_path = root / "silero_vad.int8.onnx"
        if not vad_path.exists() or vad_path.stat().st_size < 50_000:
            report(0.02, "Downloading Silero VAD speech detector...")
            self._download_file(
                VAD_URL, vad_path, lambda p: report(0.02 + p * 0.04, "Downloading Silero VAD...")
            )

        if include_speaker_model and not self.resolve_speaker_model():
            spk_dest = root / SPEAKER_MODEL_FILENAME
            spk_tmp = spk_dest.with_suffix(".onnx.part")
            try:
                report(0.06, "Downloading Speaker Diarization voiceprint model (25 MB)...")
                self._download_file(
                    SPEAKER_MODEL_URL,
                    spk_tmp,
                    lambda p: report(0.06 + p * 0.08, f"Downloading Speaker ID model ({int(p*100)}%)..."),
                )
                if spk_dest.exists():
                    spk_dest.unlink()
                spk_tmp.rename(spk_dest)
            finally:
                if spk_tmp.exists():
                    spk_tmp.unlink()

        model_dir = root / spec.folder_name
        if model_dir.exists():
            shutil.rmtree(model_dir, ignore_errors=True)
        model_dir.mkdir(parents=True, exist_ok=True)

        tmp_archive = root / f"{spec.folder_name}.tar.bz2"
        try:
            report(0.15, f"Downloading {spec.display_name} ({spec.size_label})...")
            self._download_file(
                spec.archive_url,
                tmp_archive,
                lambda p: report(
                    0.15 + p * 0.68,
                    f"Downloading {spec.display_name} ({int(p * 100)}%)...",
                ),
            )
            report(0.86, "Extracting neural model weights...")
            safe_extract_tar(tmp_archive, model_dir)
            resolved = self.resolve_preset(preset)
            if resolved is None:
                raise RuntimeError(f"Model files missing after extracting {spec.display_name}")
            report(1.0, f"{spec.display_name} + Speaker Diarization ready offline!")
            return resolved
        except Exception:
            shutil.rmtree(model_dir, ignore_errors=True)
            raise
        finally:
            if tmp_archive.exists():
                tmp_archive.unlink()

    def resolve_llm_model(self, preset: LocalLlmPreset) -> str:
        spec = LLM_PRESETS[preset]
        for root in self._search_roots():
            cand = root / "llm" / spec.file_name
            if cand.exists() and cand.stat().st_size > 10_000_000:
                return str(cand)
        return ""

    def is_llm_ready(self, preset: LocalLlmPreset) -> bool:
        return bool(self.resolve_llm_model(preset))

    def resolve_llama_server(self) -> str:
        for root in self._search_roots():
            rt = root / "llama_cpp_runtime"
            if rt.exists():
                for cand in rt.rglob("llama-server.exe"):
                    if cand.is_file():
                        return str(cand)
        return ""

    def ensure_llama_server(
        self, on_progress: Callable[[float, str], None] | None = None
    ) -> str:
        existing = self.resolve_llama_server()
        if existing:
            return existing
        rt_dir = self.get_models_root() / "llama_cpp_runtime"
        rt_dir.mkdir(parents=True, exist_ok=True)
        zip_path = self.get_models_root() / "llama_cpp_win_cpu.zip"
        try:
            if on_progress:
                on_progress(0.02, "Downloading offline LLM runtime (llama.cpp 24 MB)...")
            self._download_file(
                LLAMA_CPP_SERVER_URL,
                zip_path,
                lambda p: on_progress and on_progress(0.02 + p * 0.14, f"Downloading LLM runtime ({int(p * 100)}%)..."),
            )
            safe_extract_zip(zip_path, rt_dir)
            srv = self.resolve_llama_server()
            if not srv:
                raise RuntimeError("llama-server.exe missing after extracting runtime archive.")
            return srv
        finally:
            if zip_path.exists():
                zip_path.unlink()

    def download_llm_preset(
        self,
        preset: LocalLlmPreset,
        on_progress: Callable[[float, str], None] | None = None,
    ) -> str:
        if preset in (LocalLlmPreset.QWEN3_4B, LocalLlmPreset.NEMOTRON_BOLT_E4B) and not self.is_llm_ready(LocalLlmPreset.QWEN25_15B):
            self.download_llm_preset(LocalLlmPreset.QWEN25_15B, on_progress)
        spec = LLM_PRESETS[preset]
        if sys.platform == "win32":
            self.ensure_llama_server(on_progress)

        llm_dir = self.get_models_root() / "llm"
        llm_dir.mkdir(parents=True, exist_ok=True)
        dest = llm_dir / spec.file_name
        part = llm_dir / f"{spec.file_name}.part"
        try:
            if on_progress:
                on_progress(0.18, f"Downloading {spec.display_name} ({spec.size_label})...")
            self._download_file(
                spec.download_url,
                part,
                lambda p: on_progress and on_progress(0.18 + p * 0.80, f"Downloading {spec.display_name} ({int(p * 100)}%)..."),
            )
            if spec.sha256:
                with part.open("rb") as downloaded:
                    if hashlib.file_digest(downloaded, "sha256").hexdigest() != spec.sha256:
                        raise ValueError("The downloaded model failed checksum verification.")
            part.replace(dest)
            if on_progress:
                on_progress(1.0, f"{spec.display_name} ready offline!")
            return str(dest)
        finally:
            if part.exists():
                part.unlink()

    @staticmethod
    def _download_file(
        url: str, dest: Path, on_progress: Callable[[float], None]
    ) -> None:
        safe_url = validate_https_download_url(url)
        with requests.get(
            safe_url, stream=True, timeout=60, verify=True, allow_redirects=True
        ) as resp:
            validate_https_download_url(resp.url or safe_url)
            resp.raise_for_status()
            total = int(resp.headers.get("content-length") or 0)
            received = 0
            with dest.open("wb") as f:
                for chunk in resp.iter_content(chunk_size=65536):
                    if not chunk:
                        continue
                    f.write(chunk)
                    received += len(chunk)
                    if total > 0:
                        on_progress(min(1.0, received / total))
