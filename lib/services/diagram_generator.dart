import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import '../models/meeting_models.dart';
import 'security_service.dart';

class DiagramGenerator {
  static const List<(int border, int tint, int dark)> _palette = [
    (0xFF4F46E5, 0xFFEEF2FF, 0xFF312E81), // Indigo
    (0xFF0D9488, 0xFFF0FDFA, 0xFF134E4A), // Teal
    (0xFF2563EB, 0xFFEFF6FF, 0xFF1E3A8A), // Blue
    (0xFFD97706, 0xFFFFFBEB, 0xFF78350F), // Amber
    (0xFF7C3AED, 0xFFF5F3FF, 0xFF4C1D95), // Violet
    (0xFF059669, 0xFFECFDF5, 0xFF064E3B), // Emerald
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

  static String _detectKind(TopicExplanation te) {
    final hay = '${te.topic} ${te.simpleMeaning} ${te.realExample}'.toLowerCase();
    const tableWords = [
      'group by', 'power query', 'pivot', 'sql', 'table', 'join', 'vlookup',
      'xlookup', 'aggregate', 'dataframe', 'pandas', 'excel', 'column', 'rows',
      'dataset',
    ];
    if (tableWords.any(hay.contains)) return 'table_transform';
    const cmpWords = [
      ' vs ', 'versus', 'compare', 'comparison', 'difference between', 'tradeoff',
    ];
    if (cmpWords.any(hay.contains)) return 'comparison';
    return 'process';
  }

  static ({
    String inTitle,
    List<List<String>> inRows,
    String opLabel,
    List<List<String>> outRows,
  }) _sampleTableData(TopicExplanation te) {
    final hay = '${te.topic} ${te.simpleMeaning} ${te.realExample}'.toLowerCase();
    if (hay.contains('join') || hay.contains('lookup')) {
      return (
        inTitle: 'Table A + Table B',
        inRows: const [
          ['ID', 'Name', 'DeptID'],
          ['101', 'Asha', 'D1 -> Eng'],
          ['102', 'Ravi', 'D2 -> Sales'],
          ['103', 'Meera', 'D1 -> Eng'],
        ],
        opLabel: 'Match on Key ID',
        outRows: const [
          ['ID', 'Name', 'Department'],
          ['101', 'Asha', 'Eng'],
          ['102', 'Ravi', 'Sales'],
          ['103', 'Meera', 'Eng'],
        ],
      );
    }
    if (hay.contains('pivot')) {
      return (
        inTitle: 'Long Raw Table',
        inRows: const [
          ['Month', 'Region', 'Sales'],
          ['Jan', 'North', '200'],
          ['Jan', 'South', '150'],
          ['Feb', 'North', '240'],
        ],
        opLabel: 'Pivot Region Columns',
        outRows: const [
          ['Month', 'North', 'South'],
          ['Jan', '200', '150'],
          ['Feb', '240', '0'],
        ],
      );
    }
    return (
      inTitle: 'Input Table (Raw Rows)',
      inRows: const [
        ['Category', 'Item', 'Sales'],
        ['Fruit', 'Apple', '10'],
        ['Fruit', 'Banana', '20'],
        ['Veg', 'Carrot', '15'],
      ],
      opLabel: 'Group By Category (Sum)',
      outRows: const [
        ['Category', 'Total Sales'],
        ['Fruit', '30  (10+20)'],
        ['Veg', '15'],
      ],
    );
  }

  static Future<bool> _renderTopicPng(
    File outFile,
    TopicExplanation te,
    int idx,
  ) async {
    try {
      const w = 1200.0;
      const h = 680.0;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, w, h));

      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, w, h),
        ui.Paint()..color = const ui.Color(0xFFF8FAFC),
      );

      final (accent, tint, dark) = _palette[idx % _palette.length];
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, w, 92),
        ui.Paint()
          ..shader = ui.Gradient.linear(
            const ui.Offset(0, 0),
            const ui.Offset(w, 92),
            [ui.Color(dark), ui.Color(accent)],
          ),
      );

      final kind = _detectKind(te);
      final tag = kind == 'table_transform'
          ? 'DATA TRANSFORMATION DIAGRAM'
          : kind == 'comparison'
              ? 'CONCEPT COMPARISON DIAGRAM'
              : 'VISUAL CONCEPT & STEP FLOW';

      _drawText(
        canvas,
        tag,
        x: 36,
        y: 16,
        maxWidth: w - 72,
        fontSize: 13,
        colorValue: 0xFFCBD5E1,
        weight: ui.FontWeight.bold,
      );
      _drawText(
        canvas,
        _trunc(te.topic, 58),
        x: 36,
        y: 38,
        maxWidth: w - 72,
        fontSize: 27,
        colorValue: 0xFFFFFFFF,
        weight: ui.FontWeight.bold,
        maxLines: 1,
      );

      // Simple Intuition box
      final sumRect = ui.RRect.fromRectAndRadius(
        const ui.Rect.fromLTWH(36, 112, w - 72, 76),
        const ui.Radius.circular(10),
      );
      canvas.drawRRect(sumRect, ui.Paint()..color = ui.Color(tint));
      canvas.drawRRect(
        sumRect,
        ui.Paint()
          ..color = ui.Color(accent)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      _drawText(
        canvas,
        'Simple Intuition:',
        x: 52,
        y: 120,
        maxWidth: 200,
        fontSize: 13,
        colorValue: dark,
        weight: ui.FontWeight.bold,
      );
      _drawText(
        canvas,
        _trunc(te.simpleMeaning, 175),
        x: 52,
        y: 140,
        maxWidth: w - 104,
        fontSize: 14,
        colorValue: 0xFF1E293B,
        maxLines: 2,
      );

      if (kind == 'table_transform') {
        final tData = _sampleTableData(te);

        void drawTable(
          double tx,
          double ty,
          double tw,
          List<List<String>> rows,
          String titleTxt,
          int hdrColor,
        ) {
          _drawText(
            canvas,
            titleTxt,
            x: tx,
            y: ty - 28,
            maxWidth: tw,
            fontSize: 15,
            colorValue: hdrColor,
            weight: ui.FontWeight.bold,
          );
          const rowH = 44.0;
          final cols = rows.first.length;
          final cw = tw / cols;
          for (var r = 0; r < rows.length; r++) {
            final ry = ty + r * rowH;
            for (var c = 0; c < cols; c++) {
              final rx = tx + c * cw;
              final rect = ui.Rect.fromLTWH(rx, ry, cw, rowH);
              canvas.drawRect(
                rect,
                ui.Paint()
                  ..color = ui.Color(
                    r == 0
                        ? hdrColor
                        : (r.isOdd ? 0xFFEEF2FF : 0xFFFFFFFF),
                  ),
              );
              canvas.drawRect(
                rect,
                ui.Paint()
                  ..color = const ui.Color(0xFF94A3B8)
                  ..style = ui.PaintingStyle.stroke
                  ..strokeWidth = 1.2,
              );
              _drawText(
                canvas,
                _trunc(rows[r][c], 18),
                x: rx + 8,
                y: ry + 12,
                maxWidth: cw - 16,
                fontSize: 13,
                colorValue: r == 0 ? 0xFFFFFFFF : 0xFF0F172A,
                weight: r == 0 ? ui.FontWeight.bold : ui.FontWeight.normal,
                maxLines: 1,
              );
            }
          }
        }

        drawTable(44, 250, 390, tData.inRows, tData.inTitle, 0xFF334155);
        drawTable(w - 434, 250, 390, tData.outRows, 'Result Output Table', accent);

        final midRect = ui.RRect.fromRectAndRadius(
          const ui.Rect.fromLTWH(458, 286, w - 916, 78),
          const ui.Radius.circular(12),
        );
        canvas.drawRRect(midRect, ui.Paint()..color = ui.Color(dark));
        _drawText(
          canvas,
          _trunc(tData.opLabel, 34),
          x: 468,
          y: 306,
          maxWidth: w - 936,
          fontSize: 14,
          colorValue: 0xFFFFFFFF,
          weight: ui.FontWeight.bold,
          align: ui.TextAlign.center,
          maxLines: 2,
        );
        final arr = ui.Paint()
          ..color = ui.Color(accent)
          ..strokeWidth = 3.0;
        canvas.drawLine(const ui.Offset(436, 325), const ui.Offset(456, 325), arr);
        canvas.drawLine(const ui.Offset(w - 456, 325), const ui.Offset(w - 436, 325), arr);
      } else if (kind == 'comparison') {
        final parts = te.topic.split(RegExp(r'\s+(?:vs\.?|versus|and)\s+', caseSensitive: false));
        final leftLbl = parts.isNotEmpty ? parts[0].trim() : 'Approach A';
        final rightLbl = parts.length > 1 ? parts[1].trim() : 'Approach B';
        final steps = te.workflowSteps.isNotEmpty
            ? te.workflowSteps
            : [te.howSpeakerExplained, te.realExample];
        final cols = [(leftLbl, 44.0, 0xFF2563EB), (rightLbl, w / 2 + 16, 0xFF0D9488)];
        for (var ci = 0; ci < cols.length; ci++) {
          final (lbl, bx, cHex) = cols[ci];
          final cw = w / 2 - 60;
          final rRect = ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(bx, 214, cw, 280),
            const ui.Radius.circular(12),
          );
          canvas.drawRRect(rRect, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
          canvas.drawRRect(
            rRect,
            ui.Paint()
              ..color = ui.Color(cHex)
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 2.0,
          );
          canvas.drawRect(
            ui.Rect.fromLTWH(bx, 214, cw, 44),
            ui.Paint()..color = ui.Color(cHex),
          );
          _drawText(
            canvas,
            _trunc(lbl, 34),
            x: bx + 14,
            y: 226,
            maxWidth: cw - 28,
            fontSize: 16,
            colorValue: 0xFFFFFFFF,
            weight: ui.FontWeight.bold,
          );
          final body = ci < steps.length ? steps[ci] : te.simpleMeaning;
          _drawText(
            canvas,
            _trunc(body, 220),
            x: bx + 16,
            y: 274,
            maxWidth: cw - 32,
            fontSize: 14,
            colorValue: 0xFF1E293B,
            maxLines: 8,
          );
        }
      } else {
        final steps = te.workflowSteps.isNotEmpty
            ? te.workflowSteps.take(4).toList()
            : [
                te.simpleMeaning,
                te.howSpeakerExplained.isNotEmpty
                    ? te.howSpeakerExplained
                    : 'Apply core logic sequentially',
                te.realExample.isNotEmpty ? te.realExample : 'Verify output',
              ];
        const marginX = 42.0;
        const gap = 34.0;
        final boxW = (w - 2 * marginX - (steps.length - 1) * gap) / steps.length;
        const boxH = 260.0;
        const topY = 224.0;
        for (var i = 0; i < steps.length; i++) {
          final sx = marginX + i * (boxW + gap);
          final (scHex, _, sdHex) = _palette[(idx + i) % _palette.length];
          final card = ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(sx, topY, boxW, boxH),
            const ui.Radius.circular(12),
          );
          canvas.drawRRect(card, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
          canvas.drawRRect(
            card,
            ui.Paint()
              ..color = ui.Color(scHex)
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 2.0,
          );
          canvas.drawRect(
            ui.Rect.fromLTWH(sx, topY, boxW, 38),
            ui.Paint()..color = ui.Color(sdHex),
          );
          _drawText(
            canvas,
            'Step ${i + 1}',
            x: sx + 12,
            y: topY + 10,
            maxWidth: boxW - 24,
            fontSize: 14,
            colorValue: 0xFFFFFFFF,
            weight: ui.FontWeight.bold,
          );
          _drawText(
            canvas,
            _trunc(steps[i], 170),
            x: sx + 14,
            y: topY + 50,
            maxWidth: boxW - 28,
            fontSize: 14,
            colorValue: 0xFF1E293B,
            maxLines: 8,
          );
          if (i < steps.length - 1) {
            final arr = ui.Paint()
              ..color = ui.Color(accent)
              ..strokeWidth = 3.0;
            final ax1 = sx + boxW + 4;
            final ax2 = sx + boxW + gap - 6;
            const ay = topY + boxH * 0.5;
            canvas.drawLine(ui.Offset(ax1, ay), ui.Offset(ax2, ay), arr);
            canvas.drawLine(ui.Offset(ax2 - 8, ay - 6), ui.Offset(ax2, ay), arr);
            canvas.drawLine(ui.Offset(ax2 - 8, ay + 6), ui.Offset(ax2, ay), arr);
          }
        }
      }

      // Worked Example Box at bottom
      final exRect = ui.RRect.fromRectAndRadius(
        const ui.Rect.fromLTWH(36, 520, w - 72, 124),
        const ui.Radius.circular(10),
      );
      canvas.drawRRect(exRect, ui.Paint()..color = const ui.Color(0xFFF0FDFA));
      canvas.drawRRect(
        exRect,
        ui.Paint()
          ..color = const ui.Color(0xFF0F766E)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
      _drawText(
        canvas,
        'Worked Example:',
        x: 52,
        y: 528,
        maxWidth: 220,
        fontSize: 14,
        colorValue: 0xFF0F766E,
        weight: ui.FontWeight.bold,
      );
      _drawText(
        canvas,
        _trunc(
          te.realExample.isNotEmpty ? te.realExample : te.howSpeakerExplained,
          260,
        ),
        x: 52,
        y: 552,
        maxWidth: w - 104,
        fontSize: 14,
        colorValue: 0xFF0F172A,
        maxLines: 4,
      );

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

  static String _esc(String v) => v
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static Future<void> _writeTopicSvg(
    File outFile,
    TopicExplanation te,
    int idx,
  ) async {
    final (accent, tint, dark) = _palette[idx % _palette.length];
    String hex(int c) => '#${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    final steps = te.workflowSteps.isNotEmpty
        ? te.workflowSteps.take(4).toList()
        : [te.simpleMeaning];
    final bw = ((1120 - (steps.length - 1) * 24) / math.max(1, steps.length)).floor();
    final boxes = StringBuffer();
    for (var i = 0; i < steps.length; i++) {
      final x = 40 + i * (bw + 24);
      boxes
        ..writeln('<rect x="$x" y="210" width="$bw" height="240" rx="12" fill="#FFFFFF" stroke="${hex(accent)}" stroke-width="2"/>')
        ..writeln('<rect x="$x" y="210" width="$bw" height="38" rx="8" fill="${hex(dark)}"/>')
        ..writeln('<text x="${x + 14}" y="235" fill="#FFFFFF" font-family="sans-serif" font-size="14" font-weight="bold">Step ${i + 1}</text>')
        ..writeln('<text x="${x + 14}" y="274" fill="#1E293B" font-family="sans-serif" font-size="13">${_esc(_trunc(steps[i], 60))}</text>');
    }
    final svg = '''<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="680" viewBox="0 0 1200 680">
<rect width="1200" height="680" fill="#F8FAFC"/>
<rect width="1200" height="92" fill="${hex(dark)}"/>
<text x="36" y="60" fill="#FFFFFF" font-family="sans-serif" font-size="26" font-weight="bold">${_esc(_trunc(te.topic, 54))}</text>
<rect x="36" y="112" width="1128" height="76" rx="10" fill="${hex(tint)}" stroke="${hex(accent)}"/>
<text x="52" y="156" fill="#0F172A" font-family="sans-serif" font-size="15">${_esc(_trunc(te.simpleMeaning, 115))}</text>
${boxes.toString()}
<rect x="36" y="500" width="1128" height="120" rx="10" fill="#F0FDFA" stroke="#0F766E"/>
<text x="52" y="554" fill="#0F172A" font-family="sans-serif" font-size="15">Example: ${_esc(_trunc(te.realExample, 110))}</text>
</svg>
''';
    await outFile.writeAsString(svg);
  }

  static Future<File?> _tryFetchEducationalImage(
    String topicName,
    Directory diagDir,
    int idx,
  ) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    final clean = topicName.replaceAll(RegExp(r'[^a-zA-Z0-9\s_-]+'), ' ').trim();
    if (clean.isEmpty) return null;
    final words = clean.split(RegExp(r'\s+'));
    final candidates = [
      words.take(4).join('_'),
      if (words.length > 2) words.take(2).join('_'),
    ];
    for (final cand in candidates) {
      try {
        final apiUri = SecurityService.validateHttpsDownloadUrl(
          'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(cand)}',
        );
        final r = await http
            .get(apiUri, headers: {'User-Agent': 'EchoNote/1.0.3'})
            .timeout(const Duration(seconds: 3));
        if (r.statusCode != 200) continue;
        final data = jsonDecode(r.body) as Map<String, dynamic>;
        final thumb =
            ((data['thumbnail'] as Map<String, dynamic>?)?['source'] as String?) ??
                '';
        final low = thumb.toLowerCase();
        if (!low.endsWith('.png') &&
            !low.endsWith('.jpg') &&
            !low.endsWith('.jpeg')) {
          continue;
        }
        final thumbUri = SecurityService.validateHttpsDownloadUrl(thumb);
        final imgResp = await http.get(thumbUri).timeout(const Duration(seconds: 4));
        final raw = imgResp.bodyBytes;
        if (imgResp.statusCode != 200 || raw.length < 1024 || raw.length > 2500000) {
          continue;
        }
        final isPng = raw.length >= 4 &&
            raw[0] == 0x89 &&
            raw[1] == 0x50 &&
            raw[2] == 0x4E &&
            raw[3] == 0x47;
        final isJpg = raw.length >= 3 && raw[0] == 0xFF && raw[1] == 0xD8 && raw[2] == 0xFF;
        if (!isPng && !isJpg) continue;
        final dest = File(
          '${diagDir.path}${Platform.pathSeparator}topic_${idx}_ref.${isPng ? 'png' : 'jpg'}',
        );
        await dest.writeAsBytes(raw);
        return dest;
      } catch (_) {}
    }
    return null;
  }

  /// Generates a dedicated educational explanation diagram per topic (plus optional Wikimedia reference).
  static Future<List<({File file, String relPath, String caption})>> generateTopicVisuals({
    required Directory targetDir,
    required String title,
    required List<TopicExplanation> topics,
    bool fetchWebImages = true,
  }) async {
    final diagDir = Directory('${targetDir.path}${Platform.pathSeparator}diagrams');
    if (!await diagDir.exists()) {
      await diagDir.create(recursive: true);
    }

    final items = topics.isNotEmpty
        ? topics.take(8).toList()
        : [
            TopicExplanation(
              topic: title.isNotEmpty ? title : 'Core Concept',
              timestampRange: '00:00',
              simpleMeaning: 'Clear breakdown of the main idea and how it works in practice.',
              howSpeakerExplained: 'Follows each step sequentially from input to result.',
              realExample: 'Concrete example applying the core principle.',
              workflowSteps: const [
                'Understand input',
                'Apply core rule',
                'Check final result',
              ],
            ),
          ];

    final out = <({File file, String relPath, String caption})>[];
    for (var i = 0; i < items.length; i++) {
      final te = items[i];
      final idx = i + 1;
      final pngFile = File('${diagDir.path}${Platform.pathSeparator}topic_$idx.png');
      final svgFile = File('${diagDir.path}${Platform.pathSeparator}topic_$idx.svg');
      await _writeTopicSvg(svgFile, te, i);
      final okPng = await _renderTopicPng(pngFile, te, i);
      final primaryFile = okPng ? pngFile : svgFile;
      final relPath = okPng ? 'diagrams/topic_$idx.png' : 'diagrams/topic_$idx.svg';
      if (fetchWebImages) {
        await _tryFetchEducationalImage(te.topic, diagDir, idx);
      }
      out.add((
        file: primaryFile,
        relPath: relPath,
        caption: 'Visual Diagram — ${te.topic}',
      ));
    }
    return out;
  }

  /// Compatibility wrapper returning first two generated visual relative paths.
  static Future<({String workflowImageRel, String speakerImageRel})> generateClassDiagrams({
    required Directory targetDir,
    required String title,
    required List<TopicExplanation> topics,
    required Map<String, SpeakerProfile> speakers,
    required List<TranscriptSegment> segments,
    bool isVideo = false,
  }) async {
    final list = await generateTopicVisuals(
      targetDir: targetDir,
      title: title,
      topics: topics,
      fetchWebImages: false,
    );
    final first = list.isNotEmpty ? list.first.relPath : 'diagrams/topic_1.png';
    final second = list.length > 1 ? list[1].relPath : first;
    return (workflowImageRel: first, speakerImageRel: second);
  }
}
