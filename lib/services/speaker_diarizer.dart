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

class _SpeakerCluster {
  _SpeakerCluster(this.speakerId, Float32List initial)
      : centroid = Float32List.fromList(initial),
        exemplars = [Float32List.fromList(initial)];

  final String speakerId;
  Float32List centroid;
  final List<Float32List> exemplars;
  int count = 1;
}

class _SessionObs {
  _SessionObs({
    required this.obsIndex,
    required this.embedding,
    required this.voicedSamples,
    required this.rms,
    required this.noisy,
    required this.isNeural,
    required this.speakerId,
  });

  final int obsIndex;
  final Float32List embedding;
  final int voicedSamples;
  final double rms;
  final bool noisy;
  final bool isNeural;
  final String speakerId;
}

/// Two-stage real-time + post-meeting neural speaker diarizer calibrated against
/// NVIDIA NeMo TitaNet-Large (0.66% EER, +0.245 separation margin) to eliminate
/// same-speaker duplicate labels across Android, iOS, and macOS.
class SpeakerDiarizer {
  static const int sampleRate = 16000;

  static const double _matchConfident = 0.62;
  static const double _matchSoft = 0.47;
  static const double _continuationShortMin = 0.40;
  static const double _newSpeakerMaxEx = 0.48;
  static const double _mergeClusterMin = 0.48;
  static const double _mergeCentroidMin = 0.52;
  static const double _shortMatchMin = 0.36;
  static const double _turnChangeSim = 0.36;

  static const int _minFirstSpeakerVoiced = 12000; // 0.75s
  static const int _minNewSpeakerVoiced = 30400; // 1.90s
  static const int _minExemplarVoiced = 25600; // 1.60s
  static const double _minCleanRms = 0.014;
  static const int _maxExemplarsPerSpk = 12;

  final List<_SpeakerCluster> _clusters = [];
  final Map<String, SpeakerProfile> _profiles = {};
  final List<_SessionObs> _observations = [];
  int _nextPersonNum = 1;
  String? _lastSpeakerId;

  void resetSession() {
    _clusters.clear();
    _profiles.clear();
    _observations.clear();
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

  static ({Float32List trimmed, double rms}) prepareSpeechForEmbedding(
    Float32List samples,
  ) {
    if (samples.isEmpty) return (trimmed: samples, rms: 0.0);
    final rawRms = _rms(samples);
    const frame = 320; // 20ms
    if (samples.length < frame * 3) {
      return (trimmed: samples, rms: rawRms);
    }

    final rmsVals = <double>[];
    for (var i = 0; i + frame <= samples.length; i += frame) {
      double acc = 0.0;
      for (var j = 0; j < frame; j++) {
        final v = samples[i + j];
        acc += v * v;
      }
      rmsVals.add(math.sqrt(acc / frame));
    }
    final sortedRms = List<double>.from(rmsVals)..sort();
    final peakRms = sortedRms.isNotEmpty
        ? sortedRms[(sortedRms.length * 0.90).floor().clamp(0, sortedRms.length - 1)]
        : rawRms;
    final gate = math.max(0.004, peakRms * 0.14);

    int firstActive = -1;
    int lastActive = -1;
    for (var idx = 0; idx < rmsVals.length; idx++) {
      if (rmsVals[idx] >= gate) {
        if (firstActive == -1) firstActive = idx;
        lastActive = idx;
      }
    }

    Float32List trimmed;
    if (firstActive != -1) {
      final lo = math.max(0, firstActive * frame - frame);
      final hi = math.min(samples.length, (lastActive + 2) * frame);
      trimmed = Float32List.sublistView(samples, lo, hi);
    } else {
      trimmed = samples;
    }

    final activeRms = _rms(trimmed);
    double maxAbs = 0.0;
    for (var i = 0; i < trimmed.length; i++) {
      final a = trimmed[i].abs();
      if (a > maxAbs) maxAbs = a;
    }

    if (activeRms >= 0.006 && maxAbs > 1e-4) {
      final gain = math.min(6.0, 0.50 / maxAbs);
      final normalized = Float32List(trimmed.length);
      for (var i = 0; i < trimmed.length; i++) {
        normalized[i] = (trimmed[i] * gain).clamp(-1.0, 1.0);
      }
      trimmed = normalized;
    } else {
      trimmed = Float32List.fromList(trimmed);
    }
    return (trimmed: trimmed, rms: math.max(rawRms, activeRms));
  }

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
    final peakRms =
        rmsVals[(rmsVals.length * 0.90).floor().clamp(0, rmsVals.length - 1)];
    final snr = peakRms / math.max(floorRms, 1e-6);
    return (floorRms > 0.028 && snr < 3.2) ||
        (floorRms > 0.018 && snr < 2.2);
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

  /// Splits a long speech segment (>= 3.6s) at true non-overlapping speaker
  /// boundaries using cached half-stride 1.5s sliding windows.
  static Future<List<Float32List>> splitOnSpeakerChanges(
    Float32List samples, {
    Future<Float32List?> Function(Float32List chunk)? neuralEmbedder,
  }) async {
    const minLen = 57600; // 3.6s @ 16kHz
    if (samples.length < minLen) return [samples];

    const win = 24000; // 1.5s
    const step = 12000; // 0.75s (k and k+2 are adjacent non-overlapping windows)
    const minTurn = 24000; // 1.5s
    final useNeural = neuralEmbedder != null;
    final turnSim = useNeural ? _turnChangeSim : 0.72;

    final winEmbs = <({int pos, Float32List? emb})>[];
    for (var pos = 0; pos + win <= samples.length; pos += step) {
      final chunk = Float32List.sublistView(samples, pos, pos + win);
      final prep = prepareSpeechForEmbedding(chunk);
      Float32List? emb;
      if (prep.rms >= _minCleanRms && prep.trimmed.length >= sampleRate) {
        if (useNeural) {
          final raw = await neuralEmbedder(prep.trimmed);
          if (raw != null) emb = normalizeEmbedding(raw);
        } else {
          emb = fallbackAcousticEmbedding(prep.trimmed);
        }
      }
      winEmbs.add((pos: pos, emb: emb));
    }

    final boundaries = <({int pos, double cos})>[];
    for (var idx = 0; idx + 2 < winEmbs.length; idx++) {
      final el = winEmbs[idx].emb;
      final er = winEmbs[idx + 2].emb;
      if (el != null && er != null) {
        final cos = _dot(el, er);
        if (cos < turnSim) {
          boundaries.add((pos: winEmbs[idx + 2].pos, cos: cos));
        }
      }
    }
    if (boundaries.isEmpty) return [samples];

    final splitPoints = <int>[];
    var lastCut = 0;
    var idx = 0;
    while (idx < boundaries.length) {
      var bestPos = boundaries[idx].pos;
      var bestCos = boundaries[idx].cos;
      var j = idx + 1;
      while (j < boundaries.length &&
          boundaries[j].pos - boundaries[idx].pos <= 22400 /* 1.4s */) {
        if (boundaries[j].cos < bestCos) {
          bestPos = boundaries[j].pos;
          bestCos = boundaries[j].cos;
        }
        j++;
      }
      idx = j;
      if (bestPos - lastCut >= minTurn && samples.length - bestPos >= minTurn) {
        final searchLo = math.max(lastCut + minTurn, bestPos - 5600);
        final searchHi = math.min(samples.length - minTurn, bestPos + 5600);
        final splitPos = _findQuietestSample(samples, searchLo, searchHi);
        splitPoints.add(splitPos);
        lastCut = splitPos;
      }
    }
    if (splitPoints.isEmpty) return [samples];

    final chunks = <Float32List>[];
    var prev = 0;
    for (final sp in splitPoints) {
      if (sp - prev >= 3200) {
        chunks.add(Float32List.sublistView(samples, prev, sp));
      }
      prev = sp;
    }
    if (samples.length - prev >= 3200) {
      chunks.add(Float32List.sublistView(samples, prev, samples.length));
    }
    return chunks.isNotEmpty ? chunks : [samples];
  }

  static int _findQuietestSample(Float32List samples, int lo, int hi) {
    if (hi - lo <= 320) return (lo + hi) ~/ 2;
    const frame = 320;
    var bestPos = (lo + hi) ~/ 2;
    var bestE = double.infinity;
    for (var idx = lo; idx < hi - frame; idx += frame ~/ 2) {
      double e = 0.0;
      for (var k = 0; k < frame; k++) {
        final v = samples[idx + k];
        e += v * v;
      }
      if (e < bestE) {
        bestE = e;
        bestPos = idx + frame ~/ 2;
      }
    }
    return bestPos;
  }

  static ({double score, double cSim, double maxEx}) _clusterScore(
    Float32List emb,
    _SpeakerCluster cl,
  ) {
    final cSim = _dot(emb, cl.centroid);
    double maxEx = cSim;
    if (cl.exemplars.isNotEmpty) {
      maxEx = -1.0;
      for (final ex in cl.exemplars) {
        final s = _dot(emb, ex);
        if (s > maxEx) maxEx = s;
      }
    }
    return (score: 0.65 * cSim + 0.35 * maxEx, cSim: cSim, maxEx: maxEx);
  }

  SpeakerAssignment identifyFromSamplesAndEmbedding(
    Float32List samples, {
    Float32List? neuralEmbedding,
  }) {
    final noisy = isNoisyClip(samples);
    final prep = prepareSpeechForEmbedding(samples);
    final voicedN = prep.trimmed.length;
    final rms = prep.rms;

    final useNeural = neuralEmbedding != null && neuralEmbedding.isNotEmpty;
    final emb = useNeural
        ? normalizeEmbedding(neuralEmbedding)
        : fallbackAcousticEmbedding(prep.trimmed);

    if (emb == null) {
      return _assignUncertain(0.0);
    }

    final obsIdx = _observations.length;
    SpeakerAssignment recordObs(SpeakerAssignment assign) {
      _observations.add(
        _SessionObs(
          obsIndex: obsIdx,
          embedding: emb,
          voicedSamples: voicedN,
          rms: rms,
          noisy: noisy,
          isNeural: useNeural,
          speakerId: assign.speakerId,
        ),
      );
      return assign;
    }

    if (_clusters.isEmpty) {
      if (voicedN < _minFirstSpeakerVoiced || rms < 0.009 || noisy) {
        return recordObs(_assignUncertain(0.0));
      }
      return recordObs(_mintNewSpeaker(emb));
    }

    final scored =
        <({_SpeakerCluster cl, double score, double cSim, double maxEx})>[];
    for (final cl in _clusters) {
      final res = _clusterScore(emb, cl);
      scored.add((
        cl: cl,
        score: res.score,
        cSim: res.cSim,
        maxEx: res.maxEx,
      ));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    final best = scored[0];
    final secondScore = scored.length > 1 ? scored[1].score : -1.0;
    final margin = best.score - secondScore;

    final double matchConfident = useNeural ? _matchConfident : 0.85;
    final double matchSoft = useNeural ? _matchSoft : 0.75;
    final double contMin = useNeural ? _continuationShortMin : 0.70;
    final double newMaxEx = useNeural ? _newSpeakerMaxEx : 0.78;
    final double shortMin = useNeural ? _shortMatchMin : 0.65;

    if (best.score >= matchConfident) {
      if (!noisy && voicedN >= _minExemplarVoiced && rms >= _minCleanRms) {
        _updateCluster(best.cl, emb);
      }
      _lastSpeakerId = best.cl.speakerId;
      return recordObs(_buildAssignment(best.cl.speakerId, best.score));
    }

    final isShortTurn = voicedN < _minNewSpeakerVoiced;
    if (best.score >= matchSoft ||
        (isShortTurn &&
            _lastSpeakerId == best.cl.speakerId &&
            best.score >= contMin)) {
      _lastSpeakerId = best.cl.speakerId;
      return recordObs(_buildAssignment(best.cl.speakerId, best.score));
    }

    if (noisy) {
      if (best.score >= 0.48) {
        return recordObs(_buildAssignment(best.cl.speakerId, best.score));
      }
      return recordObs(_assignUncertain(math.max(0.0, best.score)));
    }

    if (best.score < matchSoft &&
        best.maxEx < newMaxEx &&
        voicedN >= _minNewSpeakerVoiced &&
        rms >= _minCleanRms) {
      return recordObs(_mintNewSpeaker(emb));
    }

    if (best.score >= shortMin && (_clusters.length == 1 || margin >= 0.03)) {
      return recordObs(_buildAssignment(best.cl.speakerId, best.score));
    }

    return recordObs(_assignUncertain(math.max(0.0, best.score)));
  }

  /// Post-meeting global agglomerative clustering eliminating duplicate speaker labels
  /// and renumbering active speakers sequentially (Person 1, Person 2, ...).
  Map<String, SpeakerProfile> reclusterSegments(List<TranscriptSegment> segments) {
    if (segments.isEmpty || _observations.isEmpty) {
      return profiles;
    }
    final remapped = _runGlobalRecluster(segments.length);
    for (var i = 0; i < remapped.assignments.length; i++) {
      final a = remapped.assignments[i];
      segments[i].speakerId = a.speakerId;
      segments[i].speakerLabel = a.speakerLabel;
      segments[i].confidence = a.confidence;
    }
    return remapped.profiles;
  }

  ({
    List<SpeakerAssignment> assignments,
    Map<String, SpeakerProfile> profiles,
  }) _runGlobalRecluster(int targetCount) {
    final n = math.min(targetCount, _observations.length);
    final isNeural = _observations.any((o) => o.isNeural);
    final mergeLinkMin = isNeural ? _mergeClusterMin : 0.78;
    final mergeCentMin = isNeural ? _mergeCentroidMin : 0.80;
    final assignMin = isNeural ? _shortMatchMin : 0.65;

    final groups = <String, List<_SessionObs>>{};
    for (var i = 0; i < n; i++) {
      final obs = _observations[i];
      if (obs.speakerId != uncertainSpeakerId) {
        groups.putIfAbsent(obs.speakerId, () => []).add(obs);
      }
    }

    // Recover recurring distinct voices gated as Uncertain during noisy/short turns
    var promoIdx = 0;
    final uncertainCandidates = [
      for (var i = 0; i < n; i++)
        if (_observations[i].speakerId == uncertainSpeakerId &&
            !_observations[i].noisy &&
            _observations[i].voicedSamples >= 21600 /* 1.35s */ &&
            _observations[i].rms >= 0.011)
          _observations[i],
    ];
    final promoMinSim = isNeural ? 0.56 : 0.80;

    Float32List avgOfList(List<_SessionObs> obsList) {
      final dim = obsList.first.embedding.length;
      final sum = Float64List(dim);
      for (final o in obsList) {
        for (var d = 0; d < dim; d++) {
          sum[d] += o.embedding[d];
        }
      }
      final avg = Float32List(dim);
      for (var d = 0; d < dim; d++) {
        avg[d] = (sum[d] / obsList.length).toDouble();
      }
      return normalizeEmbedding(avg) ?? obsList.first.embedding;
    }

    for (final uObs in uncertainCandidates) {
      var nearExisting = false;
      for (final gList in groups.values) {
        final cg = avgOfList(gList);
        if (_dot(uObs.embedding, cg) >= assignMin + 0.04) {
          nearExisting = true;
          break;
        }
      }
      if (nearExisting) continue;
      var placed = false;
      for (final entry in groups.entries) {
        if (entry.key.startsWith('spk_promo_')) {
          final cp = avgOfList(entry.value);
          if (_dot(uObs.embedding, cp) >= promoMinSim) {
            entry.value.add(uObs);
            placed = true;
            break;
          }
        }
      }
      if (!placed) {
        promoIdx++;
        groups['spk_promo_$promoIdx'] = [uObs];
      }
    }

    final hasEstablished =
        groups.keys.any((k) => !k.startsWith('spk_promo_'));
    for (final k in List<String>.from(groups.keys)) {
      if (k.startsWith('spk_promo_')) {
        final pts = groups[k]!;
        final totalVoiced = pts.fold<int>(0, (sum, o) => sum + o.voicedSamples);
        if (hasEstablished && pts.length < 2 && totalVoiced < 35200 /* 2.2s */) {
          groups.remove(k);
        }
      }
    }

    if (groups.isEmpty) {
      return (assignments: const [], profiles: profiles);
    }

    Float32List centroidOf(List<_SessionObs> obsList) {
      final cleanVecs = [
        for (final o in obsList)
          if (!o.noisy && o.voicedSamples >= _minExemplarVoiced) o.embedding,
      ];
      final vecs = cleanVecs.isNotEmpty
          ? cleanVecs
          : [for (final o in obsList) o.embedding];
      final dim = vecs.first.length;
      final sum = Float64List(dim);
      for (final v in vecs) {
        for (var i = 0; i < dim; i++) {
          sum[i] += v[i];
        }
      }
      final avg = Float32List(dim);
      for (var i = 0; i < dim; i++) {
        avg[i] = (sum[i] / vecs.length).toDouble();
      }
      return normalizeEmbedding(avg) ?? vecs.first;
    }

    List<String> sortedKeys() {
      final keys = groups.keys.toList();
      keys.sort((a, b) => groups[a]!.first.obsIndex.compareTo(groups[b]!.first.obsIndex));
      return keys;
    }

    var keys = sortedKeys();
    while (keys.length > 1) {
      (String, String)? bestPair;
      double bestLink = -1.0;

      for (var i = 0; i < keys.length; i++) {
        final k1 = keys[i];
        final v1 = groups[k1]!.where((o) => !o.noisy).toList();
        final list1 = v1.isNotEmpty ? v1 : groups[k1]!;
        final c1 = centroidOf(groups[k1]!);

        for (var j = i + 1; j < keys.length; j++) {
          final k2 = keys[j];
          final v2 = groups[k2]!.where((o) => !o.noisy).toList();
          final list2 = v2.isNotEmpty ? v2 : groups[k2]!;
          final c2 = centroidOf(groups[k2]!);

          double linkSum = 0.0;
          var linkCnt = 0;
          for (var a = 0; a < math.min(12, list1.length); a++) {
            for (var b = 0; b < math.min(12, list2.length); b++) {
              linkSum += _dot(list1[a].embedding, list2[b].embedding);
              linkCnt++;
            }
          }
          final avgLink = linkCnt > 0 ? linkSum / linkCnt : 0.0;
          final centSim = _dot(c1, c2);
          if (avgLink >= mergeLinkMin || centSim >= mergeCentMin) {
            final score = math.max(avgLink, centSim);
            if (score > bestLink) {
              bestLink = score;
              bestPair = (k1, k2);
            }
          }
        }
      }

      if (bestPair == null) break;
      final keepK = bestPair.$1;
      final dropK = bestPair.$2;
      groups[keepK]!.addAll(groups[dropK]!);
      groups[keepK]!.sort((a, b) => a.obsIndex.compareTo(b.obsIndex));
      groups.remove(dropK);
      keys = sortedKeys();
    }

    if (isNeural) {
      for (final k in List<String>.from(keys)) {
        final cleanObs = [
          for (final o in groups[k]!)
            if (!o.noisy && o.voicedSamples >= _minExemplarVoiced) o,
        ];
        if (cleanObs.length < 6) continue;
        final vecs = [for (final o in cleanObs) o.embedding];
        double minSim = 1.0;
        var seedA = 0;
        var seedB = 1;
        final searchCap = math.min(vecs.length, 32);
        for (var ii = 0; ii < searchCap; ii++) {
          for (var jj = ii + 1; jj < searchCap; jj++) {
            final sim = _dot(vecs[ii], vecs[jj]);
            if (sim < minSim) {
              minSim = sim;
              seedA = ii;
              seedB = jj;
            }
          }
        }
        if (minSim >= 0.72) continue;

        var ca = Float32List.fromList(vecs[seedA]);
        var cb = Float32List.fromList(vecs[seedB]);
        for (var iter = 0; iter < 5; iter++) {
          final partA = <Float32List>[];
          final partB = <Float32List>[];
          for (final v in vecs) {
            if (_dot(v, ca) >= _dot(v, cb)) {
              partA.add(v);
            } else {
              partB.add(v);
            }
          }
          if (partA.isEmpty || partB.isEmpty) break;
          Float32List? avg(List<Float32List> pts) {
            final dim = pts.first.length;
            final sum = Float64List(dim);
            for (final p in pts) {
              for (var d = 0; d < dim; d++) {
                sum[d] += p[d];
              }
            }
            final out = Float32List(dim);
            for (var d = 0; d < dim; d++) {
              out[d] = (sum[d] / pts.length).toDouble();
            }
            return normalizeEmbedding(out);
          }

          ca = avg(partA) ?? ca;
          cb = avg(partB) ?? cb;
        }
        final partA = <Float32List>[];
        final partB = <Float32List>[];
        for (final v in vecs) {
          if (_dot(v, ca) >= _dot(v, cb)) {
            partA.add(v);
          } else {
            partB.add(v);
          }
        }
        if (partA.length < 3 || partB.length < 3) continue;
        final between = _dot(ca, cb);
        final cohA =
            partA.fold<double>(0.0, (s, v) => s + _dot(v, ca)) / partA.length;
        final cohB =
            partB.fold<double>(0.0, (s, v) => s + _dot(v, cb)) / partB.length;
        if (between < 0.72 &&
            cohA >= 0.84 &&
            cohB >= 0.84 &&
            (math.min(cohA, cohB) - between) >= 0.16) {
          final grpA = [
            for (final o in groups[k]!)
              if (_dot(o.embedding, ca) >= _dot(o.embedding, cb)) o,
          ];
          final grpB = [
            for (final o in groups[k]!)
              if (_dot(o.embedding, ca) < _dot(o.embedding, cb)) o,
          ];
          if (grpA.isNotEmpty && grpB.isNotEmpty) {
            groups[k] = grpA;
            groups['${k}_split'] = grpB;
          }
        }
      }
      keys = sortedKeys();
    }

    if (isNeural && keys.length >= 3) {
      final established = <String>[];
      for (final k in keys) {
        final voicedTotal =
            groups[k]!.fold<int>(0, (sum, o) => sum + o.voicedSamples);
        if (groups[k]!.length >= 2 || voicedTotal >= 38400 /* 2.4s */) {
          established.add(k);
        }
      }
      if (established.length >= 2) {
        for (final k in List<String>.from(keys)) {
          if (established.contains(k)) continue;
          final ck = centroidOf(groups[k]!);
          final sims = <({double s, String ek})>[];
          for (final ek in established) {
            sims.add((s: _dot(ck, centroidOf(groups[ek]!)), ek: ek));
          }
          sims.sort((a, b) => b.s.compareTo(a.s));
          final topS = sims[0].s;
          final secS = sims.length > 1 ? sims[1].s : -1.0;
          if (topS >= 0.33 && (topS - secS) >= 0.12) {
            groups[sims[0].ek]!.addAll(groups[k]!);
            groups[sims[0].ek]!.sort((a, b) => a.obsIndex.compareTo(b.obsIndex));
            groups.remove(k);
          }
        }
        keys = sortedKeys();
      }
    }

    final finalCentroids = {for (final k in keys) k: centroidOf(groups[k]!)};
    final finalExemplars = <String, List<Float32List>>{};
    for (final k in keys) {
      final clean = [
        for (final o in groups[k]!)
          if (!o.noisy && o.voicedSamples >= _minExemplarVoiced) o.embedding,
      ];
      final src = clean.isNotEmpty
          ? clean
          : [for (final o in groups[k]!) o.embedding];
      finalExemplars[k] = src.take(_maxExemplarsPerSpk).toList();
    }

    final rawAssigned = <({String oldK, double conf})>[];
    final seenOrder = <String>[];
    for (var i = 0; i < n; i++) {
      final obs = _observations[i];
      var bestK = uncertainSpeakerId;
      var bestS = 0.0;
      for (final k in keys) {
        final cSim = _dot(obs.embedding, finalCentroids[k]!);
        double maxEx = cSim;
        for (final ex in finalExemplars[k]!) {
          final es = _dot(obs.embedding, ex);
          if (es > maxEx) maxEx = es;
        }
        final s = 0.65 * cSim + 0.35 * maxEx;
        if (s > bestS) {
          bestS = s;
          bestK = k;
        }
      }
      if (obs.noisy && bestS < 0.45) {
        rawAssigned.add((oldK: uncertainSpeakerId, conf: math.max(0.0, bestS)));
      } else if (bestS >= assignMin || keys.length == 1) {
        if (!seenOrder.contains(bestK)) seenOrder.add(bestK);
        rawAssigned.add((oldK: bestK, conf: bestS.clamp(0.0, 1.0)));
      } else {
        rawAssigned.add((oldK: uncertainSpeakerId, conf: math.max(0.0, bestS)));
      }
    }

    final remap = <String, int>{
      for (var idx = 0; idx < seenOrder.length; idx++) seenOrder[idx]: idx + 1,
    };
    final newProfiles = <String, SpeakerProfile>{};
    _clusters.clear();
    for (final entry in remap.entries) {
      final oldK = entry.key;
      final newNum = entry.value;
      final newSid = 'spk_$newNum';
      final label = 'Person $newNum';
      final oldProf = _profiles[oldK];
      newProfiles[newSid] = SpeakerProfile(
        speakerId: newSid,
        defaultLabel: label,
        customName: oldProf?.customName ?? '',
        colorArgb: speakerColorForIndex(newNum),
      );
      final cl = _SpeakerCluster(newSid, finalCentroids[oldK]!);
      cl.exemplars
        ..clear()
        ..addAll(finalExemplars[oldK]!);
      cl.count = groups[oldK]!.length;
      _clusters.add(cl);
    }
    _nextPersonNum = remap.length + 1;

    final assignments = <SpeakerAssignment>[];
    for (final item in rawAssigned) {
      if (item.oldK == uncertainSpeakerId || !remap.containsKey(item.oldK)) {
        newProfiles.putIfAbsent(
          uncertainSpeakerId,
          () => SpeakerProfile(
            speakerId: uncertainSpeakerId,
            defaultLabel: 'Uncertain',
            colorArgb: uncertainSpeakerColorArgb,
          ),
        );
        assignments.add(SpeakerAssignment(
          speakerId: uncertainSpeakerId,
          speakerLabel: newProfiles[uncertainSpeakerId]!.displayName,
          confidence: item.conf,
        ));
      } else {
        final newSid = 'spk_${remap[item.oldK]}';
        assignments.add(SpeakerAssignment(
          speakerId: newSid,
          speakerLabel: newProfiles[newSid]!.displayName,
          confidence: item.conf,
        ));
      }
    }

    _profiles
      ..clear()
      ..addAll(newProfiles);

    return (assignments: assignments, profiles: profiles);
  }

  SpeakerAssignment _mintNewSpeaker(Float32List emb) {
    final num = _nextPersonNum++;
    final sid = 'spk_$num';
    final label = 'Person $num';
    _clusters.add(_SpeakerCluster(sid, emb));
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

  static void _updateCluster(_SpeakerCluster cl, Float32List emb) {
    if (cl.exemplars.length < _maxExemplarsPerSpk) {
      double maxSim = 0.0;
      for (final ex in cl.exemplars) {
        final s = _dot(emb, ex);
        if (s > maxSim) maxSim = s;
      }
      if (cl.exemplars.isEmpty || maxSim < 0.94) {
        cl.exemplars.add(Float32List.fromList(emb));
      }
    }
    final alpha = math.max(0.08, 1.0 / (cl.count + 2));
    final blended = Float32List(cl.centroid.length);
    double normSq = 0.0;
    for (var i = 0; i < blended.length; i++) {
      final v = (1.0 - alpha) * cl.centroid[i] + alpha * emb[i];
      blended[i] = v;
      normSq += v * v;
    }
    final norm = math.sqrt(normSq);
    if (norm > 1e-8) {
      for (var i = 0; i < blended.length; i++) {
        cl.centroid[i] = blended[i] / norm;
      }
      cl.count++;
    }
  }
}
