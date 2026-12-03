import 'dart:math' as math;
import 'dart:typed_data';

import '../models/meeting_models.dart';

class SpeakerAssignment {
  const SpeakerAssignment({
    required this.speakerId,
    required this.speakerLabel,
    required this.confidence,
  });

  final String speakerId;
  final String speakerLabel;
  final double confidence;
}

class _CentroidSlot {
  _CentroidSlot(this.speakerId, Float32List initial)
      : centroid = Float32List.fromList(initial);

  final String speakerId;
  Float32List centroid;
}

/// Real-time voice-based speaker diarizer matching Python/TitaNet behavior
/// on Android and Windows without fixed participant counts upfront.
class SpeakerDiarizer {
  static const int sampleRate = 16000;
  static const double _matchConfidentLong = 0.855;
  static const double _matchSoftLong = 0.833;
  static const double _newSpeakerMaxSimLong = 0.832;
  static const double _matchConfidentMed = 0.78;
  static const double _matchSoftMed = 0.68;
  static const double _newSpeakerMaxSimMed = 0.65;
  static const int _minNewSpeakerSamples = 16800; // 1.05s
  static const int _longTurnSamples = 44800; // 2.8s
  static const int _minUncertainSamples = 13600; // 0.85s
  static const double _minCleanRms = 0.015;

  final List<_CentroidSlot> _slots = [];
  final Map<String, SpeakerProfile> _profiles = {};
  int _nextPersonNum = 1;
  String? _lastSpeakerId;

  void resetSession() {
    _slots.clear();
    _profiles.clear();
    _nextPersonNum = 1;
    _lastSpeakerId = null;
  }

  Map<String, SpeakerProfile> get profiles => {
        for (final e in _profiles.entries)
          e.key: SpeakerProfile(
            speakerId: e.value.speakerId,
            defaultLabel: e.value.defaultLabel,
            customName: e.value.customName,
            colorArgb: e.value.colorArgb,
          ),
      };

  static bool isNoisyClip(Float32List samples) {
    const frame = 320;
    if (samples.length < frame * 6) return false;
    final rmsVals = <double>[];
    for (var i = 0; i + frame <= samples.length; i += frame) {
      double acc = 0.0;
      for (var j = 0; j < frame; j++) {
        final v = samples[i + j];
        acc += v * v;
      }
      rmsVals.add(math.sqrt(acc / frame));
    }
    if (rmsVals.length < 6) return false;
    rmsVals.sort();
    final floorRms = rmsVals[(rmsVals.length * 0.15).floor()];
    final peakRms = rmsVals[(rmsVals.length * 0.90).floor().clamp(0, rmsVals.length - 1)];
    final snr = peakRms / math.max(floorRms, 1e-6);
    return floorRms > 0.015 && snr < 5.0;
  }

  static double _rms(Float32List samples) {
    if (samples.isEmpty) return 0.0;
    double acc = 0.0;
    for (var i = 0; i < samples.length; i++) {
      acc += samples[i] * samples[i];
    }
    return math.sqrt(acc / samples.length);
  }

  static double _dot(Float32List a, Float32List b) {
    final len = math.min(a.length, b.length);
    double sum = 0.0;
    for (var i = 0; i < len; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }

  static Float32List? normalizeEmbedding(Float32List raw) {
    if (raw.isEmpty) return null;
    double normSq = 0.0;
    for (var i = 0; i < raw.length; i++) {
      normSq += raw[i] * raw[i];
    }
    final norm = math.sqrt(normSq);
    if (norm <= 1e-8) return null;
    final out = Float32List(raw.length);
    for (var i = 0; i < raw.length; i++) {
      out[i] = raw[i] / norm;
    }
    return out;
  }

  /// Lightweight spectral band energy profile fallback when neural embeddings aren't available.
  static Float32List? fallbackAcousticEmbedding(Float32List samples) {
    if (samples.length < 1024) return null;
    const bands = 16;
    final sums = Float64List(bands);
    var frames = 0;
    const frameLen = 256;
    const hop = 128;
    for (var idx = 0; idx + frameLen <= samples.length; idx += hop) {
      double frameSq = 0.0;
      for (var k = 0; k < frameLen; k++) {
        final v = samples[idx + k];
        frameSq += v * v;
      }
      if (math.sqrt(frameSq / frameLen) < 0.008) continue;
      // 16 log-spaced DFT magnitudes from 125 Hz .. 6000 Hz
      for (var b = 0; b < bands; b++) {
        final freq = 125.0 * math.pow(48.0, b / (bands - 1));
        final omega = 2.0 * math.pi * freq / sampleRate;
        double re = 0.0;
        double im = 0.0;
        for (var k = 0; k < frameLen; k++) {
          final v = samples[idx + k];
          re += v * math.cos(omega * k);
          im -= v * math.sin(omega * k);
        }
        sums[b] += math.log(math.sqrt(re * re + im * im) + 1e-6);
      }
      frames++;
    }
    if (frames == 0) return null;
    double mean = 0.0;
    final vec = Float32List(bands);
    for (var b = 0; b < bands; b++) {
      vec[b] = sums[b] / frames;
      mean += vec[b];
    }
    mean /= bands;
    for (var b = 0; b < bands; b++) {
      vec[b] -= mean;
    }
    return normalizeEmbedding(vec);
  }

  SpeakerAssignment identifyFromSamplesAndEmbedding(
    Float32List samples, {
    Float32List? neuralEmbedding,
  }) {
    final n = samples.length;
    final rms = _rms(samples);
    final noisy = isNoisyClip(samples);

    final useNeural = neuralEmbedding != null && neuralEmbedding.isNotEmpty;
    final emb = useNeural
        ? normalizeEmbedding(neuralEmbedding)
        : fallbackAcousticEmbedding(samples);

    if (emb == null) {
      return _assignUncertain(0.0);
    }

    if (_slots.isEmpty) {
      if (n < (0.75 * sampleRate).toInt() || rms < 0.010 || noisy) {
        return _assignUncertain(0.0);
      }
      return _mintNewSpeaker(emb);
    }

    final sims = <(double, _CentroidSlot)>[];
    for (final slot in _slots) {
      sims.add((_dot(emb, slot.centroid), slot));
    }
    sims.sort((a, b) => b.$1.compareTo(a.$1));

    final bestSim = sims[0].$1;
    final bestSlot = sims[0].$2;
    final secondSim = sims.length > 1 ? sims[1].$1 : -1.0;
    final margin = bestSim - secondSim;

    final bool isLong = n >= _longTurnSamples;
    final double matchConfident = useNeural
        ? (isLong ? _matchConfidentLong : _matchConfidentMed)
        : 0.88;
    final double matchSoft = useNeural
        ? (isLong ? _matchSoftLong : _matchSoftMed)
        : 0.78;
    final double newMaxSim = useNeural
        ? (isLong ? _newSpeakerMaxSimLong : _newSpeakerMaxSimMed)
        : 0.75;

    if (bestSim >= matchConfident) {
      if (!noisy && n >= _longTurnSamples && rms >= _minCleanRms) {
        _updateCentroid(bestSlot, emb, 0.16);
      }
      _lastSpeakerId = bestSlot.speakerId;
      return _buildAssignment(bestSlot.speakerId, bestSim);
    }

    if (bestSim >= matchSoft) {
      _lastSpeakerId = bestSlot.speakerId;
      return _buildAssignment(bestSlot.speakerId, bestSim);
    }

    if (_lastSpeakerId == bestSlot.speakerId &&
        bestSim >= (newMaxSim - 0.025)) {
      return _buildAssignment(bestSlot.speakerId, bestSim);
    }

    if (noisy) {
      if (bestSim >= 0.72) {
        return _buildAssignment(bestSlot.speakerId, bestSim);
      }
      return _assignUncertain(math.max(0.0, bestSim));
    }

    if (bestSim < newMaxSim &&
        n >= _minNewSpeakerSamples &&
        rms >= _minCleanRms) {
      return _mintNewSpeaker(emb);
    }

    if (n < _minUncertainSamples && bestSim >= 0.68) {
      return _buildAssignment(bestSlot.speakerId, bestSim);
    }

    if (n < _minUncertainSamples || rms < _minCleanRms || margin < 0.04) {
      return _assignUncertain(math.max(0.0, bestSim));
    }

    _lastSpeakerId = bestSlot.speakerId;
    return _buildAssignment(bestSlot.speakerId, bestSim);
  }

  SpeakerAssignment _mintNewSpeaker(Float32List emb) {
    final num = _nextPersonNum++;
    final sid = 'spk_$num';
    final label = 'Person $num';
    _slots.add(_CentroidSlot(sid, emb));
    _profiles[sid] = SpeakerProfile(
      speakerId: sid,
      defaultLabel: label,
      colorArgb: speakerColorForIndex(num),
    );
    _lastSpeakerId = sid;
    return SpeakerAssignment(speakerId: sid, speakerLabel: label, confidence: 1.0);
  }

  SpeakerAssignment _assignUncertain(double confidence) {
    _profiles.putIfAbsent(
      uncertainSpeakerId,
      () => SpeakerProfile(
        speakerId: uncertainSpeakerId,
        defaultLabel: 'Uncertain',
        colorArgb: uncertainSpeakerColorArgb,
      ),
    );
    return SpeakerAssignment(
      speakerId: uncertainSpeakerId,
      speakerLabel: _profiles[uncertainSpeakerId]!.displayName,
      confidence: confidence,
    );
  }

  SpeakerAssignment _buildAssignment(String sid, double sim) {
    final prof = _profiles[sid]!;
    return SpeakerAssignment(
      speakerId: sid,
      speakerLabel: prof.displayName,
      confidence: sim.clamp(0.0, 1.0),
    );
  }

  static void _updateCentroid(_CentroidSlot slot, Float32List emb, double alpha) {
    final blended = Float32List(slot.centroid.length);
    double normSq = 0.0;
    for (var i = 0; i < blended.length; i++) {
      final v = (1.0 - alpha) * slot.centroid[i] + alpha * emb[i];
      blended[i] = v;
      normSq += v * v;
    }
    final norm = math.sqrt(normSq);
    if (norm > 1e-8) {
      for (var i = 0; i < blended.length; i++) {
        slot.centroid[i] = blended[i] / norm;
      }
    }
  }
}
