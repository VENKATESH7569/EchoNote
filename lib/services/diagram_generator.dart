import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/meeting_models.dart';

class DiagramGenerator {
  static const List<(int border, int header)> _palette = [
    (0xFF4F46E5, 0xFF312E81), // Indigo
    (0xFF0D9488, 0xFF134E4A), // Teal
    (0xFF2563EB, 0xFF1E3A8A), // Blue
    (0xFFD97706, 0xFF78350F), // Amber
    (0xFF7C3AED, 0xFF4C1D95), // Violet
    (0xFF059669, 0xFF064E3B), // Emerald
  ];

  static String _trunc(String text, int maxLen) {
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.length <= maxLen) return clean;
    return '${clean.substring(0, math.max(0, maxLen - 1)).trimRight()}…';
  }

  static void _drawText(
    ui.Canvas canvas,
    String text, {
    required double x,
    required double y,
    required double maxWidth,
    required double fontSize,
    required int colorValue,
    ui.FontWeight weight = ui.FontWeight.normal,
    int? maxLines,
    ui.TextAlign align = ui.TextAlign.left,
  }) {
    final pb = ui.ParagraphBuilder(
      ui.ParagraphStyle(
        textAlign: align,
        maxLines: maxLines,
        ellipsis: '…',
      ),
    )
      ..pushStyle(
        ui.TextStyle(
          color: ui.Color(colorValue),
          fontSize: fontSize,
          fontWeight: weight,
        ),
      )
      ..addText(text);
    final paragraph = pb.build()
      ..layout(ui.ParagraphConstraints(width: math.max(10.0, maxWidth)));
    canvas.drawParagraph(paragraph, ui.Offset(x, y));
  }

  static Future<bool> _renderWorkflowPng(
    File outFile,
    String title,
    List<TopicExplanation> topics,
    bool isVideo,
  ) async {
    try {
      const w = 1280.0;
      const h = 760.0;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, w, h));

      // Background
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, w, h),
        ui.Paint()..color = const ui.Color(0xFF0F172A),
      );

      // Header gradient
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, w, 108),
        ui.Paint()
          ..shader = ui.Gradient.linear(
            const ui.Offset(0, 0),
            const ui.Offset(w, 108),
            const [ui.Color(0xFF312E81), ui.Color(0xFF0F766E)],
          ),
      );

      final modeTag = isVideo
          ? 'VIDEO / CLASS VISUAL WORKFLOW'
          : 'MEETING & CLASS CONCEPT WORKFLOW';
      _drawText(
        canvas,
        '$modeTag  •  ECHONOTE v1.0.3',
        x: 36,
        y: 16,
        maxWidth: w - 72,
        fontSize: 13,
        colorValue: 0xFFA5B4FC,
        weight: ui.FontWeight.bold,
      );
      _drawText(
        canvas,
        _trunc(title.isEmpty ? 'Class Explanation Workflow' : title, 62),
        x: 36,
        y: 40,
        maxWidth: w - 72,
        fontSize: 26,
        colorValue: 0xFFF8FAFC,
        weight: ui.FontWeight.bold,
        maxLines: 1,
      );
      _drawText(
        canvas,
        'Step-by-step simple learning map covering every topic, speaker explanation & worked example',
        x: 36,
        y: 76,
        maxWidth: w - 72,
        fontSize: 14,
        colorValue: 0xFFCBD5E1,
        maxLines: 1,
      );

      final nodes = topics.isNotEmpty
          ? topics.take(6).toList()
          : [
              const TopicExplanation(
                topic: 'Class Overview',
                timestampRange: '00:00',
                simpleMeaning: 'Complete walkthrough of recorded points.',
                howSpeakerExplained: 'Explained chronologically.',
                realExample: 'Key metrics and takeaways.',
              ),
            ];

      final cols = math.min(3, math.max(1, nodes.length));
      final rows = nodes.length > 3 ? 2 : 1;
      const marginX = 42.0;
      const gapX = 46.0;
      const gapY = 58.0;
      const topY = 148.0;
      final cardW = (w - 2 * marginX - (cols - 1) * gapX) / cols;
      final cardH = rows == 2 ? 250.0 : 360.0;

      final centers = <(double, double)>[];
      for (var i = 0; i < nodes.length; i++) {
        final t = nodes[i];
        final r = i ~/ 3;
        final c = i % 3;
        final cx = marginX + c * (cardW + gapX);
        final cy = topY + r * (cardH + gapY);
        centers.add((cx, cy));

        final (borderHex, fillHex) = _palette[i % _palette.length];
        final cardRect = ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(cx, cy, cardW, cardH),
          const ui.Radius.circular(14),
        );
        canvas.drawRRect(cardRect, ui.Paint()..color = const ui.Color(0xFF1E293B));
        canvas.drawRRect(
          cardRect,
          ui.Paint()
            ..color = ui.Color(borderHex)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 2.5,
        );

        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(cx, cy, cardW, 40),
            const ui.Radius.circular(12),
          ),
          ui.Paint()..color = ui.Color(fillHex),
        );
        canvas.drawRect(
          ui.Rect.fromLTWH(cx, cy + 20, cardW, 20),
          ui.Paint()..color = ui.Color(fillHex),
        );

        _drawText(
          canvas,
          'Topic ${i + 1}  •  ${t.timestampRange}',
          x: cx + 14,
          y: cy + 10,
          maxWidth: cardW - 28,
          fontSize: 14,
          colorValue: 0xFFF8FAFC,
          weight: ui.FontWeight.bold,
          maxLines: 1,
        );
        _drawText(
          canvas,
          _trunc(t.topic, 54),
          x: cx + 14,
          y: cy + 48,
          maxWidth: cardW - 28,
          fontSize: 17,
          colorValue: 0xFFE2E8F0,
          weight: ui.FontWeight.bold,
          maxLines: 2,
        );
        _drawText(
          canvas,
          'Simple Idea: ${_trunc(t.simpleMeaning, 110)}',
          x: cx + 14,
          y: cy + 102,
          maxWidth: cardW - 28,
          fontSize: 13.5,
          colorValue: 0xFF94A3B8,
          maxLines: 3,
        );

        final exRect = ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(cx + 12, cy + cardH - 68, cardW - 24, 54),
          const ui.Radius.circular(8),
        );
        canvas.drawRRect(exRect, ui.Paint()..color = const ui.Color(0xFF0F172A));
        canvas.drawRRect(
          exRect,
          ui.Paint()
            ..color = ui.Color(borderHex)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        _drawText(
          canvas,
          'Example: ${_trunc(t.realExample, 78)}',
          x: cx + 20,
          y: cy + cardH - 61,
          maxWidth: cardW - 40,
          fontSize: 12,
          colorValue: 0xFF38BDF8,
          maxLines: 2,
        );
      }

      final arrowPaint = ui.Paint()
        ..color = const ui.Color(0xFF38BDF8)
        ..strokeWidth = 3.0
        ..strokeCap = ui.StrokeCap.round;

      for (var i = 0; i < centers.length - 1; i++) {
        final (x1, y1) = centers[i];
        final (x2, y2) = centers[i + 1];
        if (i == 2) {
          final sx = x1 + cardW * 0.5;
          final sy = y1 + cardH;
          final ex = x2 + cardW * 0.5;
          final ey = y2;
          final midY = (sy + ey) * 0.5;
          canvas.drawLine(ui.Offset(sx, sy), ui.Offset(sx, midY), arrowPaint);
          canvas.drawLine(ui.Offset(sx, midY), ui.Offset(ex, midY), arrowPaint);
          canvas.drawLine(ui.Offset(ex, midY), ui.Offset(ex, ey - 5), arrowPaint);
          canvas.drawLine(ui.Offset(ex - 7, ey - 14), ui.Offset(ex, ey - 4), arrowPaint);
          canvas.drawLine(ui.Offset(ex + 7, ey - 14), ui.Offset(ex, ey - 4), arrowPaint);
        } else {
          final sx = x1 + cardW;
          final sy = y1 + cardH * 0.5;
          final ex = x2 - 6;
          final ey = y2 + cardH * 0.5;
          canvas.drawLine(ui.Offset(sx, sy), ui.Offset(ex, ey), arrowPaint);
          canvas.drawLine(ui.Offset(ex - 9, ey - 7), ui.Offset(ex, ey), arrowPaint);
          canvas.drawLine(ui.Offset(ex - 9, ey + 7), ui.Offset(ex, ey), arrowPaint);
        }
      }

      final pic = recorder.endRecording();
      final img = await pic.toImage(w.toInt(), h.toInt());
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      pic.dispose();
      if (bytes == null) return false;
      await outFile.writeAsBytes(Uint8List.view(bytes.buffer));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _renderSpeakerJourneyPng(
    File outFile,
    String title,
    List<TopicExplanation> topics,
    Map<String, SpeakerProfile> speakers,
    List<TranscriptSegment> segments,
    bool isVideo,
  ) async {
    try {
      const w = 1280.0;
      const h = 760.0;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, w, h));

      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, w, h),
        ui.Paint()..color = const ui.Color(0xFF0B1120),
      );
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, w, 108),
        ui.Paint()
          ..shader = ui.Gradient.linear(
            const ui.Offset(0, 0),
            const ui.Offset(w, 108),
            const [ui.Color(0xFF1E293B), ui.Color(0xFF4338CA)],
          ),
      );

      _drawText(
        canvas,
        'HOW THE SPEAKER EXPLAINED THE CLASS  •  TIMELINE WALKTHROUGH',
        x: 36,
        y: 16,
        maxWidth: w - 72,
        fontSize: 13,
        colorValue: 0xFF5EEAD4,
        weight: ui.FontWeight.bold,
      );
      _drawText(
        canvas,
        _trunc(title.isEmpty ? 'Speaker Teaching Flow' : title, 62),
        x: 36,
        y: 40,
        maxWidth: w - 72,
        fontSize: 25,
        colorValue: 0xFFF8FAFC,
        weight: ui.FontWeight.bold,
        maxLines: 1,
      );

      final speakerBadges = <(String name, int color)>[];
      if (isVideo) {
        speakerBadges.add(('Instructor / Narrator', 0xFF2DD4BF));
      } else {
        for (final entry in speakers.entries) {
          if (entry.key == uncertainSpeakerId) continue;
          speakerBadges.add((entry.value.displayName, entry.value.colorArgb));
        }
        if (speakerBadges.isEmpty) {
          speakerBadges.add(('Speaker 1', 0xFF818CF8));
        }
      }

      var px = 36.0;
      for (final (name, color) in speakerBadges.take(6)) {
        final pillW = (name.length * 8.0 + 26.0).clamp(92.0, 180.0);
        final pill = ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(px, 78, pillW, 22),
          const ui.Radius.circular(11),
        );
        canvas.drawRRect(pill, ui.Paint()..color = const ui.Color(0xFF0F172A));
        canvas.drawRRect(
          pill,
          ui.Paint()
            ..color = ui.Color(color)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
        _drawText(
          canvas,
          _trunc(name, 20),
          x: px + 4,
          y: 81,
          maxWidth: pillW - 8,
          fontSize: 11.5,
          colorValue: color,
          weight: ui.FontWeight.bold,
          align: ui.TextAlign.center,
          maxLines: 1,
        );
        px += pillW + 10;
      }

      final items = topics.isNotEmpty
          ? topics.take(5).toList()
          : [
              TopicExplanation(
                topic: 'Session Walkthrough',
                timestampRange: segments.isNotEmpty ? segments.first.clockLabel : '00:00',
                simpleMeaning:
                    segments.isNotEmpty ? _trunc(segments.first.text, 100) : '',
                howSpeakerExplained: 'Direct chronological walkthrough.',
                realExample:
                    segments.isNotEmpty ? _trunc(segments.last.text, 90) : '',
              ),
            ];

      const spineX = 120.0;
      const startY = 140.0;
      final rowH = math.min(114.0, (h - startY - 26.0) / math.max(1, items.length));

      if (items.length > 1) {
        canvas.drawLine(
          const ui.Offset(spineX, startY + 30),
          ui.Offset(spineX, startY + (items.length - 1) * rowH + 30),
          ui.Paint()
            ..color = const ui.Color(0xFF334155)
            ..strokeWidth = 3,
        );
      }

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final ry = startY + i * rowH;
        final (accent, _) = _palette[i % _palette.length];

        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(18, ry + 16, 78, 28),
            const ui.Radius.circular(8),
          ),
          ui.Paint()..color = const ui.Color(0xFF1E293B),
        );
        _drawText(
          canvas,
          _trunc(item.timestampRange.split('–').first.trim(), 10),
          x: 18,
          y: ry + 22,
          maxWidth: 78,
          fontSize: 12,
          colorValue: 0xFF38BDF8,
          weight: ui.FontWeight.bold,
          align: ui.TextAlign.center,
          maxLines: 1,
        );

        canvas.drawCircle(
          ui.Offset(spineX, ry + 30),
          14,
          ui.Paint()..color = ui.Color(accent),
        );
        canvas.drawCircle(
          ui.Offset(spineX, ry + 30),
          14,
          ui.Paint()
            ..color = const ui.Color(0xFFF8FAFC)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 2,
        );
        _drawText(
          canvas,
          '${i + 1}',
          x: spineX - 14,
          y: ry + 21,
          maxWidth: 28,
          fontSize: 13,
          colorValue: 0xFFFFFFFF,
          weight: ui.FontWeight.bold,
          align: ui.TextAlign.center,
          maxLines: 1,
        );

        canvas.drawLine(
          ui.Offset(spineX + 14, ry + 30),
          ui.Offset(spineX + 42, ry + 30),
          ui.Paint()
            ..color = ui.Color(accent)
            ..strokeWidth = 2,
        );

        final cardRect = ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(spineX + 42, ry + 4, w - spineX - 74, rowH - 14),
          const ui.Radius.circular(12),
        );
        canvas.drawRRect(cardRect, ui.Paint()..color = const ui.Color(0xFF1E293B));
        canvas.drawRRect(
          cardRect,
          ui.Paint()
            ..color = ui.Color(accent)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );

        _drawText(
          canvas,
          _trunc(item.topic, 76),
          x: cardRect.left + 16,
          y: cardRect.top + 8,
          maxWidth: cardRect.width - 32,
          fontSize: 16,
          colorValue: 0xFFF8FAFC,
          weight: ui.FontWeight.bold,
          maxLines: 1,
        );
        _drawText(
          canvas,
          'How Explained: ${_trunc(item.howSpeakerExplained, 190)}',
          x: cardRect.left + 16,
          y: cardRect.top + 34,
          maxWidth: cardRect.width - 32,
          fontSize: 13,
          colorValue: 0xFFCBD5E1,
          maxLines: 3,
        );
      }

      final pic = recorder.endRecording();
      final img = await pic.toImage(w.toInt(), h.toInt());
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      pic.dispose();
      if (bytes == null) return false;
      await outFile.writeAsBytes(Uint8List.view(bytes.buffer));
      return true;
    } catch (_) {
      return false;
    }
  }

  static String _esc(String raw) => raw
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static Future<void> _writeFallbackSvg(
    File outFile,
    String title,
    List<TopicExplanation> topics,
    String subtitle,
  ) async {
    final nodes = topics.isNotEmpty
        ? topics.take(6).toList()
        : [
            const TopicExplanation(
              topic: 'Class Overview',
              timestampRange: '00:00',
              simpleMeaning: 'Complete structured walkthrough.',
              howSpeakerExplained: 'Covered chronologically.',
              realExample: 'Key takeaways and examples.',
            ),
          ];
    final buf = StringBuffer()
      ..writeln('<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="720" viewBox="0 0 1280 720">')
      ..writeln('<rect width="1280" height="720" fill="#0F172A"/>')
      ..writeln('<rect width="1280" height="96" fill="#312E81"/>')
      ..writeln('<text x="36" y="48" fill="#F8FAFC" font-family="sans-serif" font-size="24" font-weight="bold">${_esc(_trunc(title, 56))}</text>')
      ..writeln('<text x="36" y="76" fill="#CBD5E1" font-family="sans-serif" font-size="14">${_esc(subtitle)}</text>');
    for (var i = 0; i < nodes.length; i++) {
      final t = nodes[i];
      final x = 40 + (i % 3) * 405;
      final y = 130 + (i ~/ 3) * 280;
      final accent = '#${(_palette[i % _palette.length].$1 & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
      buf
        ..writeln('<rect x="$x" y="$y" width="365" height="230" rx="14" fill="#1E293B" stroke="$accent" stroke-width="2.5"/>')
        ..writeln('<text x="${x + 16}" y="${y + 32}" fill="$accent" font-family="sans-serif" font-size="14" font-weight="bold">Step ${i + 1} (${_esc(t.timestampRange)})</text>')
        ..writeln('<text x="${x + 16}" y="${y + 62}" fill="#F8FAFC" font-family="sans-serif" font-size="16" font-weight="bold">${_esc(_trunc(t.topic, 34))}</text>')
        ..writeln('<text x="${x + 16}" y="${y + 98}" fill="#CBD5E1" font-family="sans-serif" font-size="13">${_esc(_trunc(t.simpleMeaning, 46))}</text>')
        ..writeln('<text x="${x + 16}" y="${y + 138}" fill="#94A3B8" font-family="sans-serif" font-size="12">${_esc(_trunc(t.howSpeakerExplained, 48))}</text>')
        ..writeln('<text x="${x + 16}" y="${y + 195}" fill="#38BDF8" font-family="sans-serif" font-size="12">Ex: ${_esc(_trunc(t.realExample, 44))}</text>');
    }
    buf.writeln('</svg>');
    await outFile.writeAsString(buf.toString());
  }

  static Future<({String workflowImageRel, String speakerImageRel})> generateClassDiagrams({
    required Directory targetDir,
    required String title,
    required List<TopicExplanation> topics,
    required Map<String, SpeakerProfile> speakers,
    required List<TranscriptSegment> segments,
    bool isVideo = false,
  }) async {
    final diagDir = Directory('${targetDir.path}${Platform.pathSeparator}diagrams');
    if (!await diagDir.exists()) {
      await diagDir.create(recursive: true);
    }

    final wfPng = File('${diagDir.path}${Platform.pathSeparator}class_workflow.png');
    final spkPng = File('${diagDir.path}${Platform.pathSeparator}speaker_journey.png');
    final wfSvg = File('${diagDir.path}${Platform.pathSeparator}class_workflow.svg');
    final spkSvg = File('${diagDir.path}${Platform.pathSeparator}speaker_journey.svg');

    await _writeFallbackSvg(wfSvg, title, topics, 'End-to-End Class Workflow & Worked Examples');
    await _writeFallbackSvg(spkSvg, title, topics, 'How the Speaker Explained Every Concept Step by Step');

    final okWf = await _renderWorkflowPng(wfPng, title, topics, isVideo);
    final okSpk = await _renderSpeakerJourneyPng(spkPng, title, topics, speakers, segments, isVideo);

    return (
      workflowImageRel: okWf ? 'diagrams/class_workflow.png' : 'diagrams/class_workflow.svg',
      speakerImageRel: okSpk ? 'diagrams/speaker_journey.png' : 'diagrams/speaker_journey.svg',
    );
  }
}
