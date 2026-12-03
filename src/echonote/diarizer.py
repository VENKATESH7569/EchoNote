from __future__ import annotations

import threading
from dataclasses import dataclass

import numpy as np
import sherpa_onnx

from .models import (
    UNCERTAIN_SPEAKER_COLOR,
    UNCERTAIN_SPEAKER_ID,
    SpeakerProfile,
    speaker_color_for_index,
)

SAMPLE_RATE = 16000

# Calibrated empirically against NeMo TitaNet-Small (with legacy WeSpeaker fallback):
# - TitaNet same speaker (>=2.8s turn): ~0.86 - 0.97; (1.1-2.8s turn): ~0.78 - 0.86
# - TitaNet cross speaker (different male/female): ~0.13 - 0.834
_MATCH_CONFIDENT_LONG = 0.855
_MATCH_SOFT_LONG = 0.833
_NEW_SPEAKER_MAX_SIM_LONG = 0.832
_MATCH_CONFIDENT_MED = 0.78
_MATCH_SOFT_MED = 0.68
_NEW_SPEAKER_MAX_SIM_MED = 0.65
_TURN_CHANGE_SIM = 0.70
_MIN_NEW_SPEAKER_SAMPLES = int(1.05 * SAMPLE_RATE)
_LONG_TURN_SAMPLES = int(2.8 * SAMPLE_RATE)
_MIN_UNCERTAIN_FALLBACK_SAMPLES = int(0.85 * SAMPLE_RATE)
_MIN_CLEAN_RMS = 0.015


@dataclass
class SpeakerAssignment:
    speaker_id: str
    speaker_label: str
    confidence: float


class _CentroidSlot:
    def __init__(self, speaker_id: str, embedding: np.ndarray) -> None:
        self.speaker_id = speaker_id
        self.centroid = embedding.copy()
        self.count = 1


class SpeakerDiarizer:
    """Real-time neural voice-based speaker diarizer with uncertainty protection.

    Uses WeSpeaker ResNet34-LM ONNX embeddings via sherpa-onnx when available,
    and falls back to spectral log-energy + pitch-profile embeddings offline.
    """

    def __init__(self, speaker_model_path: str = "") -> None:
        self._lock = threading.Lock()
        self._extractor: sherpa_onnx.SpeakerEmbeddingExtractor | None = None
        self._slots: list[_CentroidSlot] = []
        self._profiles: dict[str, SpeakerProfile] = {}
        self._next_person_num = 1
        self._last_speaker_id: str | None = None
        self._last_speaker_rms: float = 0.0

        if speaker_model_path:
            self.load_model(speaker_model_path)

    @property
    def has_neural_extractor(self) -> bool:
        return self._extractor is not None

    def load_model(self, model_path: str) -> None:
        with self._lock:
            if not model_path:
                self._extractor = None
                return
            cfg = sherpa_onnx.SpeakerEmbeddingExtractorConfig(
                model=model_path,
                num_threads=2,
                provider="cpu",
                debug=False,
            )
            self._extractor = sherpa_onnx.SpeakerEmbeddingExtractor(cfg)

    def reset_session(self) -> None:
        with self._lock:
            self._slots.clear()
            self._profiles.clear()
            self._next_person_num = 1
            self._last_speaker_id = None
            self._last_speaker_rms = 0.0

    def get_profiles(self) -> dict[str, SpeakerProfile]:
        with self._lock:
            return {
                k: SpeakerProfile(
                    speaker_id=v.speaker_id,
                    default_label=v.default_label,
                    custom_name=v.custom_name,
                    color_hex=v.color_hex,
                )
                for k, v in self._profiles.items()
            }

    def split_on_speaker_changes(self, samples: np.ndarray) -> list[np.ndarray]:
        """Splits a long speech segment (>= 3.4s) if voiceprints shift mid-utterance."""
        if len(samples) < int(3.4 * SAMPLE_RATE):
            return [samples]

        win = int(1.6 * SAMPLE_RATE)
        hop = int(0.8 * SAMPLE_RATE)
        windows: list[tuple[int, np.ndarray]] = []
        pos = 0
        while pos + win <= len(samples):
            sub = samples[pos : pos + win]
            rms = float(np.sqrt(np.mean(sub * sub)))
            if rms >= _MIN_CLEAN_RMS:
                emb = self._compute_embedding(sub)
                if emb is not None:
                    windows.append((pos, emb))
            pos += hop

        if len(windows) < 2:
            return [samples]

        split_points: list[int] = []
        last_cut = 0
        min_turn = int(1.4 * SAMPLE_RATE)

        for i in range(len(windows) - 1):
            p1, e1 = windows[i]
            p2, e2 = windows[i + 1]
            cos = float(np.dot(e1, e2))
            turn_sim = _TURN_CHANGE_SIM if self._extractor is not None else 0.76
            boundary_approx = (p1 + win + p2) // 2
            if (
                cos < turn_sim
                and boundary_approx - last_cut >= min_turn
                and len(samples) - boundary_approx >= min_turn
            ):
                # Refine split to lowest-energy quiet frame within +-350ms
                search_lo = max(last_cut + min_turn, boundary_approx - int(0.35 * SAMPLE_RATE))
                search_hi = min(len(samples) - min_turn, boundary_approx + int(0.35 * SAMPLE_RATE))
                best_split = self._find_quietest_sample(samples, search_lo, search_hi)
                split_points.append(best_split)
                last_cut = best_split

        if not split_points:
            return [samples]

        chunks: list[np.ndarray] = []
        prev = 0
        for sp in split_points:
            part = samples[prev:sp]
            if len(part) >= 3200:
                chunks.append(part)
            prev = sp
        tail = samples[prev:]
        if len(tail) >= 3200:
            chunks.append(tail)
        return chunks or [samples]

    @staticmethod
    def _find_quietest_sample(samples: np.ndarray, lo: int, hi: int) -> int:
        if hi - lo <= 320:
            return (lo + hi) // 2
        frame = 320  # 20ms
        best_pos = (lo + hi) // 2
        best_e = float("inf")
        for idx in range(lo, hi - frame, frame // 2):
            seg = samples[idx : idx + frame]
            e = float(np.mean(seg * seg))
            if e < best_e:
                best_e = e
                best_pos = idx + frame // 2
        return best_pos

    @staticmethod
    def _is_noisy_clip(samples: np.ndarray) -> bool:
        """Detects heavy stationary background noise using 15th vs 90th percentile frame RMS."""
        frame = 320  # 20ms
        if len(samples) < frame * 6:
            return False
        rms_vals = [
            float(np.sqrt(np.mean(samples[i : i + frame] ** 2)))
            for i in range(0, len(samples) - frame + 1, frame)
        ]
        if len(rms_vals) < 6:
            return False
        floor_rms = float(np.percentile(rms_vals, 15))
        peak_rms = float(np.percentile(rms_vals, 90))
        snr_ratio = peak_rms / max(floor_rms, 1e-6)
        return floor_rms > 0.015 and snr_ratio < 5.0

    def identify(self, samples: np.ndarray, source: str = "system") -> SpeakerAssignment:
        """Identifies the speaker for a speech turn, creating Person N only when distinct."""
        with self._lock:
            n = len(samples)
            rms = float(np.sqrt(np.mean(samples * samples))) if n > 0 else 0.0
            noisy = self._is_noisy_clip(samples)
            emb = self._compute_embedding(samples)

            if emb is None:
                return self._assign_uncertain(confidence=0.0)

            if not self._slots:
                # Wait for clean speech before anchoring Speaker 1
                if n < int(0.75 * SAMPLE_RATE) or rms < 0.010 or noisy:
                    return self._assign_uncertain(confidence=0.0)
                return self._mint_new_speaker(emb, rms)

            sims = sorted(
                ((float(np.dot(emb, slot.centroid)), slot) for slot in self._slots),
                key=lambda item: item[0],
                reverse=True,
            )
            best_sim, best_slot = sims[0]
            second_sim = sims[1][0] if len(sims) > 1 else -1.0
            margin = best_sim - second_sim

            if self._extractor is not None:
                is_long = n >= _LONG_TURN_SAMPLES
                match_confident = _MATCH_CONFIDENT_LONG if is_long else _MATCH_CONFIDENT_MED
                match_soft = _MATCH_SOFT_LONG if is_long else _MATCH_SOFT_MED
                new_max_sim = _NEW_SPEAKER_MAX_SIM_LONG if is_long else _NEW_SPEAKER_MAX_SIM_MED
            else:
                match_confident = 0.88
                match_soft = 0.78
                new_max_sim = 0.75

            # Strong match -> assign & refine voice centroid (never corrupt centroid with noisy/short audio)
            if best_sim >= match_confident:
                if not noisy and n >= _LONG_TURN_SAMPLES and rms >= _MIN_CLEAN_RMS:
                    self._update_centroid(best_slot, emb, alpha=0.16)
                self._last_speaker_id = best_slot.speaker_id
                self._last_speaker_rms = rms
                return self._build_assignment(best_slot.speaker_id, best_sim)

            # Moderate match -> handles mild variation / shorter sentences without splitting known voices
            if best_sim >= match_soft:
                self._last_speaker_id = best_slot.speaker_id
                self._last_speaker_rms = rms
                return self._build_assignment(best_slot.speaker_id, best_sim)

            # Same-speaker consecutive continuation guard (don't split a single speaker's consecutive sentences)
            if (
                self._last_speaker_id == best_slot.speaker_id
                and best_sim >= (new_max_sim - 0.025)
            ):
                self._last_speaker_id = best_slot.speaker_id
                self._last_speaker_rms = rms
                return self._build_assignment(best_slot.speaker_id, best_sim)

            # Noisy / overlapping speech: avoid minting false speakers from noise distortion
            if noisy:
                if best_sim >= 0.72:
                    return self._build_assignment(best_slot.speaker_id, best_sim)
                return self._assign_uncertain(confidence=max(0.0, best_sim))

            # Distinct new voice: require clean speech duration and low similarity to all known people
            if (
                best_sim < new_max_sim
                and n >= _MIN_NEW_SPEAKER_SAMPLES
                and rms >= _MIN_CLEAN_RMS
            ):
                return self._mint_new_speaker(emb, rms)

            # Very short segment (< 0.85s like "Perfect."): map softly to best known speaker if clear
            if n < _MIN_UNCERTAIN_FALLBACK_SAMPLES and best_sim >= 0.68:
                return self._build_assignment(best_slot.speaker_id, best_sim)

            # Short or ambiguous clip: never force a confident wrong speaker or fake Person N
            if n < _MIN_UNCERTAIN_FALLBACK_SAMPLES or rms < _MIN_CLEAN_RMS or margin < 0.04:
                return self._assign_uncertain(confidence=max(0.0, best_sim))

            self._last_speaker_id = best_slot.speaker_id
            return self._build_assignment(best_slot.speaker_id, best_sim)

    def _mint_new_speaker(self, emb: np.ndarray, rms: float) -> SpeakerAssignment:
        num = self._next_person_num
        self._next_person_num += 1
        sid = f"spk_{num}"
        label = f"Person {num}"
        self._slots.append(_CentroidSlot(sid, emb))
        self._profiles[sid] = SpeakerProfile(
            speaker_id=sid,
            default_label=label,
            color_hex=speaker_color_for_index(num),
        )
        self._last_speaker_id = sid
        self._last_speaker_rms = rms
        return SpeakerAssignment(speaker_id=sid, speaker_label=label, confidence=1.0)

    def _assign_uncertain(self, confidence: float) -> SpeakerAssignment:
        if UNCERTAIN_SPEAKER_ID not in self._profiles:
            self._profiles[UNCERTAIN_SPEAKER_ID] = SpeakerProfile(
                speaker_id=UNCERTAIN_SPEAKER_ID,
                default_label="Uncertain",
                color_hex=UNCERTAIN_SPEAKER_COLOR,
            )
        return SpeakerAssignment(
            speaker_id=UNCERTAIN_SPEAKER_ID,
            speaker_label=self._profiles[UNCERTAIN_SPEAKER_ID].display_name,
            confidence=confidence,
        )

    def _build_assignment(self, sid: str, sim: float) -> SpeakerAssignment:
        prof = self._profiles[sid]
        return SpeakerAssignment(
            speaker_id=sid,
            speaker_label=prof.display_name,
            confidence=max(0.0, min(1.0, sim)),
        )

    @staticmethod
    def _update_centroid(slot: _CentroidSlot, emb: np.ndarray, alpha: float) -> None:
        blended = (1.0 - alpha) * slot.centroid + alpha * emb
        norm = float(np.linalg.norm(blended))
        if norm > 1e-8:
            slot.centroid = (blended / norm).astype(np.float32)
            slot.count += 1

    def _compute_embedding(self, samples: np.ndarray) -> np.ndarray | None:
        if len(samples) < 3200:
            return None
        if self._extractor is not None:
            try:
                stream = self._extractor.create_stream()
                stream.accept_waveform(SAMPLE_RATE, samples.astype(np.float32).tolist())
                stream.input_finished()
                raw = np.asarray(self._extractor.compute(stream), dtype=np.float32)
                norm = float(np.linalg.norm(raw))
                if norm > 1e-8:
                    return raw / norm
            except Exception:
                pass
        return self._fallback_acoustic_embedding(samples)

    @staticmethod
    def _fallback_acoustic_embedding(samples: np.ndarray) -> np.ndarray | None:
        """Lightweight log-frequency spectral envelope voiceprint when ONNX model isn't loaded."""
        frame_len = 512
        hop = 256
        if len(samples) < frame_len * 2:
            return None
        hann = np.hanning(frame_len).astype(np.float32)
        edges = np.unique(np.round(np.geomspace(2, 240, 33)).astype(int))
        frames = []
        for idx in range(0, len(samples) - frame_len + 1, hop):
            fr = samples[idx : idx + frame_len] * hann
            if float(np.sqrt(np.mean(fr * fr))) < 0.008:
                continue
            spec = np.abs(np.fft.rfft(fr))[:256] + 1e-6
            log_spec = np.log(spec)
            band_means = np.array(
                [
                    float(np.mean(log_spec[edges[i] : max(edges[i] + 1, edges[i + 1])]))
                    for i in range(len(edges) - 1)
                ],
                dtype=np.float32,
            )
            band_means -= float(np.mean(band_means))
            frames.append(band_means)
        if not frames:
            return None
        vec = np.mean(frames, axis=0).astype(np.float32)
        norm = float(np.linalg.norm(vec))
        return (vec / norm) if norm > 1e-8 else None
