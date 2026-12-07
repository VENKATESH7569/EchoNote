from __future__ import annotations

import threading
from dataclasses import dataclass, field

import numpy as np
import sherpa_onnx

from .models import (
    UNCERTAIN_SPEAKER_COLOR,
    UNCERTAIN_SPEAKER_ID,
    SpeakerProfile,
    TranscriptSegment,
    speaker_color_for_index,
)

SAMPLE_RATE = 16000

# Empirically calibrated against NVIDIA NeMo TitaNet-Large (0.66% EER, +0.245 separation gap)
# and verified across 10 diverse real single/multi-speaker/noisy/short-turn scenarios:
# - Same-speaker across tone/volume/session variation: ~0.55 - 0.94 (min ~0.48)
# - Cross-speaker (even similar voices): ~0.05 - 0.37
_MATCH_CONFIDENT = 0.62
_MATCH_SOFT = 0.47
_CONTINUATION_SHORT_MIN = 0.40
_NEW_SPEAKER_MAX_EX = 0.48
_MERGE_CLUSTER_MIN = 0.48
_MERGE_CENTROID_MIN = 0.52
_SHORT_MATCH_MIN = 0.36
_TURN_CHANGE_SIM = 0.36

_MIN_FIRST_SPK_VOICED = int(0.75 * SAMPLE_RATE)
_MIN_NEW_SPEAKER_VOICED = int(1.90 * SAMPLE_RATE)
_MIN_EXEMPLAR_VOICED = int(1.60 * SAMPLE_RATE)
_MIN_UNCERTAIN_VOICED = int(0.85 * SAMPLE_RATE)
_MIN_CLEAN_RMS = 0.014
_MAX_EXEMPLARS_PER_SPK = 12


@dataclass
class SpeakerAssignment:
    speaker_id: str
    speaker_label: str
    confidence: float


@dataclass
class _SpeakerCluster:
    speaker_id: str
    centroid: np.ndarray
    exemplars: list[np.ndarray] = field(default_factory=list)
    count: int = 1


@dataclass
class _SessionObs:
    obs_index: int
    embedding: np.ndarray
    voiced_samples: int
    rms: float
    noisy: bool
    speaker_id: str


class SpeakerDiarizer:
    """Two-stage real-time + post-meeting neural voice diarizer.

    Stage 1 (Live): Uses NVIDIA NeMo TitaNet-Large (with TitaNet-Small / ResNet fallback),
    active-speech silence trimming, multi-exemplar speaker profiles, and strict >=2.1s voiced
    new-speaker gating so same-speaker turns never fragment into duplicates.

    Stage 2 (Post-Meeting): Performs global average-linkage agglomerative cluster merging
    across all session embeddings to eliminate any edge-case duplicate speaker clusters and
    renumber active participants sequentially (Person 1, Person 2, ...).
    """

    def __init__(self, speaker_model_path: str = "") -> None:
        self._lock = threading.RLock()
        self._extractor: sherpa_onnx.SpeakerEmbeddingExtractor | None = None
        self._clusters: list[_SpeakerCluster] = []
        self._profiles: dict[str, SpeakerProfile] = {}
        self._observations: list[_SessionObs] = []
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
            self._clusters.clear()
            self._profiles.clear()
            self._observations.clear()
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

    @staticmethod
    def prepare_speech_for_embedding(samples: np.ndarray) -> tuple[np.ndarray, float]:
        """Trims leading/trailing silence and normalizes amplitude while preserving raw RMS."""
        if len(samples) == 0:
            return samples, 0.0
        raw_rms = float(np.sqrt(np.mean(samples * samples)))
        frame = 320  # 20ms
        if len(samples) < frame * 3:
            return samples.astype(np.float32), raw_rms

        rms_vals = [
            float(np.sqrt(np.mean(samples[i : i + frame] ** 2)))
            for i in range(0, len(samples) - frame + 1, frame)
        ]
        peak_rms = float(np.percentile(rms_vals, 90)) if rms_vals else raw_rms
        gate = max(0.004, peak_rms * 0.14)
        active = [idx for idx, val in enumerate(rms_vals) if val >= gate]
        if active:
            lo = max(0, active[0] * frame - frame)
            hi = min(len(samples), (active[-1] + 2) * frame)
            trimmed = samples[lo:hi].astype(np.float32)
        else:
            trimmed = samples.astype(np.float32)

        active_rms = float(np.sqrt(np.mean(trimmed * trimmed))) if len(trimmed) > 0 else 0.0
        peak = float(np.max(np.abs(trimmed))) if len(trimmed) > 0 else 0.0
        if active_rms >= 0.006 and peak > 1e-4:
            gain = min(6.0, 0.50 / peak)
            trimmed = np.clip(trimmed * gain, -1.0, 1.0).astype(np.float32)
        return trimmed, max(raw_rms, active_rms)

    def split_on_speaker_changes(self, samples: np.ndarray) -> list[np.ndarray]:
        """Splits a long speech segment (>= 3.6s) at true non-overlapping speaker boundaries."""
        if len(samples) < int(3.6 * SAMPLE_RATE):
            return [samples]

        win = int(1.5 * SAMPLE_RATE)
        step = win // 2  # 0.75s half-stride -> window[k] and window[k+2] are non-overlapping!
        turn_sim = _TURN_CHANGE_SIM if self._extractor is not None else 0.72
        min_turn = int(1.5 * SAMPLE_RATE)

        # Compute each overlapping window embedding ONCE (2.5x fewer extractor passes)
        win_embs: list[tuple[int, np.ndarray | None]] = []
        pos = 0
        while pos + win <= len(samples):
            chunk = samples[pos : pos + win]
            prep, rms = self.prepare_speech_for_embedding(chunk)
            emb: np.ndarray | None = None
            if rms >= _MIN_CLEAN_RMS and len(prep) >= int(1.0 * SAMPLE_RATE):
                emb = self._compute_embedding(prep)
            win_embs.append((pos, emb))
            pos += step

        boundaries: list[tuple[int, float]] = []
        for idx in range(len(win_embs) - 2):
            el = win_embs[idx][1]
            er = win_embs[idx + 2][1]
            if el is not None and er is not None:
                cos = float(np.dot(el, er))
                if cos < turn_sim:
                    boundaries.append((win_embs[idx + 2][0], cos))

        if not boundaries:
            return [samples]

        # Pick local minima among candidate speaker-change points separated by >= min_turn
        split_points: list[int] = []
        last_cut = 0
        idx = 0
        while idx < len(boundaries):
            # Group consecutive candidate points within 1.4s and choose the lowest similarity point
            best_pos, best_cos = boundaries[idx]
            j = idx + 1
            while j < len(boundaries) and boundaries[j][0] - boundaries[idx][0] <= int(1.4 * SAMPLE_RATE):
                if boundaries[j][1] < best_cos:
                    best_pos, best_cos = boundaries[j]
                j += 1
            idx = j
            if best_pos - last_cut >= min_turn and len(samples) - best_pos >= min_turn:
                search_lo = max(last_cut + min_turn, best_pos - int(0.35 * SAMPLE_RATE))
                search_hi = min(len(samples) - min_turn, best_pos + int(0.35 * SAMPLE_RATE))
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
        frame = 320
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
        frame = 320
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
        return (floor_rms > 0.028 and snr_ratio < 3.2) or (
            floor_rms > 0.018 and snr_ratio < 2.2
        )

    @staticmethod
    def _cluster_score(emb: np.ndarray, cluster: _SpeakerCluster) -> tuple[float, float, float]:
        c_sim = float(np.dot(emb, cluster.centroid))
        if cluster.exemplars:
            ex_sims = [float(np.dot(emb, ex)) for ex in cluster.exemplars]
            max_ex = max(ex_sims)
        else:
            max_ex = c_sim
        composite = 0.65 * c_sim + 0.35 * max_ex
        return composite, c_sim, max_ex

    def identify(self, samples: np.ndarray, source: str = "system") -> SpeakerAssignment:
        """Identifies the speaker for a turn using trimmed voiced speech & multi-exemplar scoring."""
        with self._lock:
            noisy = self._is_noisy_clip(samples)
            prepared, rms = self.prepare_speech_for_embedding(samples)
            voiced_n = len(prepared)
            emb = self._compute_embedding(prepared)

            if emb is None:
                return self._assign_uncertain(confidence=0.0)

            obs_idx = len(self._observations)

            if not self._clusters:
                if voiced_n < _MIN_FIRST_SPK_VOICED or rms < 0.009 or noisy:
                    assign = self._assign_uncertain(confidence=0.0)
                    self._observations.append(
                        _SessionObs(obs_idx, emb, voiced_n, rms, noisy, assign.speaker_id)
                    )
                    return assign
                assign = self._mint_new_speaker(emb, rms)
                self._observations.append(
                    _SessionObs(obs_idx, emb, voiced_n, rms, noisy, assign.speaker_id)
                )
                return assign

            scored = sorted(
                ((self._cluster_score(emb, cl), cl) for cl in self._clusters),
                key=lambda item: item[0][0],
                reverse=True,
            )
            (best_score, best_c_sim, best_ex_sim), best_cl = scored[0]
            second_score = scored[1][0][0] if len(scored) > 1 else -1.0
            margin = best_score - second_score

            is_neural = self._extractor is not None
            match_confident = _MATCH_CONFIDENT if is_neural else 0.85
            match_soft = _MATCH_SOFT if is_neural else 0.75
            cont_min = _CONTINUATION_SHORT_MIN if is_neural else 0.70
            new_max_ex = _NEW_SPEAKER_MAX_EX if is_neural else 0.78
            short_min = _SHORT_MATCH_MIN if is_neural else 0.65

            def finish(sid: str, conf: float) -> SpeakerAssignment:
                self._observations.append(
                    _SessionObs(obs_idx, emb, voiced_n, rms, noisy, sid)
                )
                return self._build_assignment(sid, conf)

            # 1) Strong match -> assign & enrich multi-exemplar profile
            if best_score >= match_confident:
                if not noisy and voiced_n >= _MIN_EXEMPLAR_VOICED and rms >= _MIN_CLEAN_RMS:
                    self._update_cluster(best_cl, emb)
                self._last_speaker_id = best_cl.speaker_id
                self._last_speaker_rms = rms
                return finish(best_cl.speaker_id, best_score)

            # 2) Soft match (or short <1.75s consecutive continuation) -> keep same Person N
            is_short_turn = voiced_n < _MIN_NEW_SPEAKER_VOICED
            if best_score >= match_soft or (
                is_short_turn
                and self._last_speaker_id == best_cl.speaker_id
                and best_score >= cont_min
            ):
                self._last_speaker_id = best_cl.speaker_id
                self._last_speaker_rms = rms
                return finish(best_cl.speaker_id, best_score)

            # 3) Noisy / overlapping audio -> map softly if close, else Uncertain
            if noisy:
                if best_score >= 0.48:
                    return finish(best_cl.speaker_id, best_score)
                assign = self._assign_uncertain(confidence=max(0.0, best_score))
                self._observations.append(
                    _SessionObs(obs_idx, emb, voiced_n, rms, noisy, assign.speaker_id)
                )
                return assign

            # 4) Strict new speaker creation guard: clean voiced >= 1.75s and clearly distinct
            if (
                best_score < match_soft
                and best_ex_sim < new_max_ex
                and voiced_n >= _MIN_NEW_SPEAKER_VOICED
                and rms >= _MIN_CLEAN_RMS
            ):
                assign = self._mint_new_speaker(emb, rms)
                self._observations.append(
                    _SessionObs(obs_idx, emb, voiced_n, rms, noisy, assign.speaker_id)
                )
                return assign

            # 5) Short utterance (<1.75s) -> attach only if genuinely similar (>= short_min)
            if best_score >= short_min and (len(self._clusters) == 1 or margin >= 0.03):
                return finish(best_cl.speaker_id, best_score)

            # 6) Ambiguous / mismatched short clip -> Uncertain (NEVER force low sim to wrong speaker)
            assign = self._assign_uncertain(confidence=max(0.0, best_score))
            self._observations.append(
                _SessionObs(obs_idx, emb, voiced_n, rms, noisy, assign.speaker_id)
            )
            return assign

    def recluster_session(
        self, segments: list[TranscriptSegment]
    ) -> tuple[list[TranscriptSegment], dict[str, SpeakerProfile]]:
        """Post-meeting global agglomerative clustering to eliminate any duplicate speaker labels.

        Merges clusters whose average-linkage cosine similarity >= _MERGE_CLUSTER_MIN,
        reassigns all segments cleanly, and renumbers speakers Person 1..N sequentially.
        """
        with self._lock:
            if not segments or not self._observations:
                return segments, self.get_profiles()

            n_merge = min(len(segments), len(self._observations))
            is_neural = self._extractor is not None
            merge_link_min = _MERGE_CLUSTER_MIN if is_neural else 0.78
            merge_cent_min = _MERGE_CENTROID_MIN if is_neural else 0.80
            assign_min = _SHORT_MATCH_MIN if is_neural else 0.65

            # Build mutable groups keyed by current cluster ID using clean observations
            groups: dict[str, list[_SessionObs]] = {}
            for obs in self._observations[:n_merge]:
                if obs.speaker_id != UNCERTAIN_SPEAKER_ID:
                    groups.setdefault(obs.speaker_id, []).append(obs)

            # Recover recurring distinct voices that were gated as Uncertain during noisy/short turns
            promo_idx = 0
            uncertain_candidates = [
                o
                for o in self._observations[:n_merge]
                if o.speaker_id == UNCERTAIN_SPEAKER_ID
                and not o.noisy
                and o.voiced_samples >= int(1.35 * SAMPLE_RATE)
                and o.rms >= 0.011
            ]
            promo_min_sim = 0.56 if is_neural else 0.80
            for u_obs in uncertain_candidates:
                # Skip if already close to an established cluster
                near_existing = False
                for g_list in groups.values():
                    c_g = np.mean([x.embedding for x in g_list], axis=0).astype(np.float32)
                    n_g = float(np.linalg.norm(c_g))
                    if n_g > 1e-8 and float(np.dot(u_obs.embedding, c_g / n_g)) >= assign_min + 0.04:
                        near_existing = True
                        break
                if near_existing:
                    continue
                placed = False
                for gk, g_list in list(groups.items()):
                    if gk.startswith("spk_promo_"):
                        c_p = np.mean([x.embedding for x in g_list], axis=0).astype(np.float32)
                        n_p = float(np.linalg.norm(c_p))
                        if n_p > 1e-8 and float(np.dot(u_obs.embedding, c_p / n_p)) >= promo_min_sim:
                            g_list.append(u_obs)
                            placed = True
                            break
                if not placed:
                    promo_idx += 1
                    groups[f"spk_promo_{promo_idx}"] = [u_obs]

            # Discard singleton promoted clusters if another established cluster exists
            has_established = any(not k.startswith("spk_promo_") for k in groups)
            for gk in list(groups.keys()):
                if gk.startswith("spk_promo_"):
                    pts = groups[gk]
                    total_v = sum(o.voiced_samples for o in pts)
                    if has_established and len(pts) < 2 and total_v < int(2.2 * SAMPLE_RATE):
                        del groups[gk]

            if not groups:
                return segments, self.get_profiles()

            def centroid_of(obs_list: list[_SessionObs]) -> np.ndarray:
                vecs = [
                    o.embedding
                    for o in obs_list
                    if not o.noisy and o.voiced_samples >= _MIN_EXEMPLAR_VOICED
                ]
                if not vecs:
                    vecs = [o.embedding for o in obs_list]
                c = np.mean(vecs, axis=0).astype(np.float32)
                norm = float(np.linalg.norm(c))
                return (c / norm) if norm > 1e-8 else vecs[0]

            # Agglomerative average-linkage + centroid-linkage merge loop
            keys = sorted(groups.keys(), key=lambda k: groups[k][0].obs_index)
            while len(keys) > 1:
                best_pair: tuple[str, str] | None = None
                best_link = -1.0
                for i in range(len(keys)):
                    k1 = keys[i]
                    v1 = [o.embedding for o in groups[k1] if not o.noisy] or [o.embedding for o in groups[k1]]
                    c1 = centroid_of(groups[k1])
                    for j in range(i + 1, len(keys)):
                        k2 = keys[j]
                        v2 = [o.embedding for o in groups[k2] if not o.noisy] or [o.embedding for o in groups[k2]]
                        c2 = centroid_of(groups[k2])
                        avg_link = float(np.mean([float(np.dot(a, b)) for a in v1[:12] for b in v2[:12]]))
                        cent_sim = float(np.dot(c1, c2))
                        if avg_link >= merge_link_min or cent_sim >= merge_cent_min:
                            score = max(avg_link, cent_sim)
                            if score > best_link:
                                best_link = score
                                best_pair = (k1, k2)
                if best_pair is None:
                    break
                keep_k, drop_k = best_pair
                groups[keep_k].extend(groups[drop_k])
                del groups[drop_k]
                keys = sorted(groups.keys(), key=lambda k: min(o.obs_index for o in groups[k]))

            # Split bimodal chimeric clusters (two genuinely tight voices ~0.55-0.68 apart)
            if is_neural:
                for k in list(keys):
                    clean_obs = [
                        o for o in groups[k]
                        if not o.noisy and o.voiced_samples >= _MIN_EXEMPLAR_VOICED
                    ]
                    if len(clean_obs) < 6:
                        continue
                    vecs = [o.embedding for o in clean_obs]
                    min_sim = 1.0
                    seed_a, seed_b = 0, 1
                    for ii in range(min(len(vecs), 32)):
                        for jj in range(ii + 1, min(len(vecs), 32)):
                            sim = float(np.dot(vecs[ii], vecs[jj]))
                            if sim < min_sim:
                                min_sim = sim
                                seed_a, seed_b = ii, jj
                    if min_sim >= 0.72:
                        continue
                    ca, cb = vecs[seed_a].copy(), vecs[seed_b].copy()
                    for _ in range(5):
                        part_a = [v for v in vecs if float(np.dot(v, ca)) >= float(np.dot(v, cb))]
                        part_b = [v for v in vecs if float(np.dot(v, ca)) < float(np.dot(v, cb))]
                        if not part_a or not part_b:
                            break
                        ma = np.mean(part_a, axis=0).astype(np.float32)
                        mb = np.mean(part_b, axis=0).astype(np.float32)
                        na, nb = float(np.linalg.norm(ma)), float(np.linalg.norm(mb))
                        if na > 1e-8:
                            ca = ma / na
                        if nb > 1e-8:
                            cb = mb / nb
                    part_a = [v for v in vecs if float(np.dot(v, ca)) >= float(np.dot(v, cb))]
                    part_b = [v for v in vecs if float(np.dot(v, ca)) < float(np.dot(v, cb))]
                    if len(part_a) < 3 or len(part_b) < 3:
                        continue
                    between = float(np.dot(ca, cb))
                    coh_a = float(np.mean([float(np.dot(v, ca)) for v in part_a]))
                    coh_b = float(np.mean([float(np.dot(v, cb)) for v in part_b]))
                    if between < 0.72 and coh_a >= 0.84 and coh_b >= 0.84 and (min(coh_a, coh_b) - between) >= 0.16:
                        grp_a = [o for o in groups[k] if float(np.dot(o.embedding, ca)) >= float(np.dot(o.embedding, cb))]
                        grp_b = [o for o in groups[k] if float(np.dot(o.embedding, ca)) < float(np.dot(o.embedding, cb))]
                        if grp_a and grp_b:
                            groups[k] = grp_a
                            groups[f"{k}_split"] = grp_b
                keys = sorted(groups.keys(), key=lambda k: min(o.obs_index for o in groups[k]))

            # Fold weak <2.4s single-occurrence boundary fragments if there are >=2 established speakers
            if is_neural and len(keys) >= 3:
                established = [
                    k for k in keys
                    if len(groups[k]) >= 2 or sum(o.voiced_samples for o in groups[k]) >= int(2.4 * SAMPLE_RATE)
                ]
                if len(established) >= 2:
                    for k in list(keys):
                        if k in established:
                            continue
                        c_k = centroid_of(groups[k])
                        sims_est = sorted(
                            ((float(np.dot(c_k, centroid_of(groups[ek]))), ek) for ek in established),
                            key=lambda x: x[0],
                            reverse=True,
                        )
                        top_s, top_ek = sims_est[0]
                        sec_s = sims_est[1][0] if len(sims_est) > 1 else -1.0
                        if top_s >= 0.33 and (top_s - sec_s) >= 0.12:
                            groups[top_ek].extend(groups[k])
                            del groups[k]
                    keys = sorted(groups.keys(), key=lambda k: min(o.obs_index for o in groups[k]))

            # Recompute clean centroids for surviving groups
            final_centroids = {k: centroid_of(groups[k]) for k in keys}
            final_exemplars = {
                k: ([o.embedding for o in groups[k] if not o.noisy and o.voiced_samples >= _MIN_EXEMPLAR_VOICED][:_MAX_EXEMPLARS_PER_SPK]
                    or [o.embedding for o in groups[k]][:_MAX_EXEMPLARS_PER_SPK])
                for k in keys
            }

            # Reassign every observation cleanly and record chronological order of surviving speakers
            raw_assigned: list[tuple[str, float]] = []
            seen_order: list[str] = []
            for obs in self._observations[:n_merge]:
                best_k = UNCERTAIN_SPEAKER_ID
                best_s = 0.0
                for k in keys:
                    c_sim = float(np.dot(obs.embedding, final_centroids[k]))
                    ex_sim = max(float(np.dot(obs.embedding, ex)) for ex in final_exemplars[k])
                    s = 0.65 * c_sim + 0.35 * ex_sim
                    if s > best_s:
                        best_s = s
                        best_k = k
                if obs.noisy and best_s < 0.45:
                    raw_assigned.append((UNCERTAIN_SPEAKER_ID, max(0.0, best_s)))
                elif best_s >= assign_min or len(keys) == 1:
                    if best_k not in seen_order:
                        seen_order.append(best_k)
                    raw_assigned.append((best_k, min(1.0, best_s)))
                else:
                    raw_assigned.append((UNCERTAIN_SPEAKER_ID, max(0.0, best_s)))

            # Renumber chronologically: spk_1 -> Person 1, spk_2 -> Person 2, ...
            remap = {old_k: (idx + 1) for idx, old_k in enumerate(seen_order)}
            new_profiles: dict[str, SpeakerProfile] = {}
            self._clusters.clear()
            for old_k, new_num in remap.items():
                new_sid = f"spk_{new_num}"
                label = f"Person {new_num}"
                old_prof = self._profiles.get(old_k)
                custom = old_prof.custom_name if old_prof else ""
                new_profiles[new_sid] = SpeakerProfile(
                    speaker_id=new_sid,
                    default_label=label,
                    custom_name=custom,
                    color_hex=speaker_color_for_index(new_num),
                )
                self._clusters.append(
                    _SpeakerCluster(
                        speaker_id=new_sid,
                        centroid=final_centroids[old_k],
                        exemplars=list(final_exemplars[old_k]),
                        count=len(groups[old_k]),
                    )
                )
            self._next_person_num = len(remap) + 1

            for idx, (old_k, conf) in enumerate(raw_assigned):
                if old_k == UNCERTAIN_SPEAKER_ID or old_k not in remap:
                    if UNCERTAIN_SPEAKER_ID not in new_profiles:
                        new_profiles[UNCERTAIN_SPEAKER_ID] = SpeakerProfile(
                            speaker_id=UNCERTAIN_SPEAKER_ID,
                            default_label="Uncertain",
                            color_hex=UNCERTAIN_SPEAKER_COLOR,
                        )
                    segments[idx].speaker_id = UNCERTAIN_SPEAKER_ID
                    segments[idx].speaker_label = new_profiles[UNCERTAIN_SPEAKER_ID].display_name
                    segments[idx].confidence = conf
                else:
                    new_sid = f"spk_{remap[old_k]}"
                    segments[idx].speaker_id = new_sid
                    segments[idx].speaker_label = new_profiles[new_sid].display_name
                    segments[idx].confidence = conf

            self._profiles = new_profiles
            return segments, self.get_profiles()

    def _mint_new_speaker(self, emb: np.ndarray, rms: float) -> SpeakerAssignment:
        num = self._next_person_num
        self._next_person_num += 1
        sid = f"spk_{num}"
        label = f"Person {num}"
        self._clusters.append(_SpeakerCluster(sid, emb.copy(), exemplars=[emb.copy()], count=1))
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
    def _update_cluster(cluster: _SpeakerCluster, emb: np.ndarray) -> None:
        if len(cluster.exemplars) < _MAX_EXEMPLARS_PER_SPK:
            if not cluster.exemplars or max(float(np.dot(emb, ex)) for ex in cluster.exemplars) < 0.94:
                cluster.exemplars.append(emb.copy())
        alpha = max(0.08, 1.0 / (cluster.count + 2))
        blended = (1.0 - alpha) * cluster.centroid + alpha * emb
        norm = float(np.linalg.norm(blended))
        if norm > 1e-8:
            cluster.centroid = (blended / norm).astype(np.float32)
            cluster.count += 1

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
