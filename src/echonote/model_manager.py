from __future__ import annotations

import os
import shutil
import sys
import tarfile
from dataclasses import dataclass
from enum import Enum
from pathlib import Path
from typing import Callable

import requests

from .models import AsrPreset, default_data_root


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
    "nemo_en_titanet_small.onnx"
)
SPEAKER_MODEL_FILENAME = "nemo_en_titanet_small.onnx"

ASR_PRESETS: dict[AsrPreset, AsrModelSpec] = {
    AsrPreset.PARAKEET_TDT_V2: AsrModelSpec(
        preset=AsrPreset.PARAKEET_TDT_V2,
        display_name="NVIDIA Parakeet TDT 0.6B v2 (Top Accuracy)",
        subtitle="#1 Free Offline English model (~6.9% WER, native punctuation & capitalization).",
        size_label="460 MB",
        archive_url="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8.tar.bz2",
        folder_name="parakeet_tdt_06b_v2",
        family=AsrFamily.PARAKEET_TRANSDUCER,
    ),
    AsrPreset.PARAKEET_TDT_V3: AsrModelSpec(
        preset=AsrPreset.PARAKEET_TDT_V3,
        display_name="NVIDIA Parakeet TDT 0.6B v3 (25 Languages)",
        subtitle="Top multilingual European + English model (~7.0% WER) with native punctuation.",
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
        for fname in (SPEAKER_MODEL_FILENAME, "wespeaker_en_voxceleb_resnet34_LM.onnx"):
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
            on_progress(0.05, "Downloading NVIDIA TitaNet Speaker ID model (38 MB)...")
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
            with tarfile.open(tmp_archive, "r:bz2") as tf:
                tf.extractall(model_dir, filter="data")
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

    @staticmethod
    def _download_file(
        url: str, dest: Path, on_progress: Callable[[float], None]
    ) -> None:
        with requests.get(url, stream=True, timeout=60) as resp:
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
