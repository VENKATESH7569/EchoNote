import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import '../models/meeting_models.dart';
import 'query_study.dart' show loadStudyReferences, loadPublicImageTopics, publicImageTopic;
import 'package:crypto/crypto.dart';

class DiagramGenerator {
  static const List<(int border, int tint, int dark)> _palette = [
    (0xFF4F46E5, 0xFFEEF2FF, 0xFF312E81), // Indigo
    (0xFF0D9488, 0xFFF0FDFA, 0xFF134E4A), // Teal
    (0xFF2563EB, 0xFFEFF6FF, 0xFF1E3A8A), // Blue
    (0xFFD97706, 0xFFFFFBEB, 0xFF78350F), // Amber
    (0xFF7C3AED, 0xFFF5F3FF, 0xFF4C1D95), // Violet
    (0xFF059669, 0xFFECFDF5, 0xFF064E3B), // Emerald
  ];

  static const Map<String, (int border, int tint)> _roleColors = {
    'input': (0xFF334155, 0xFFF1F5F9),
    'primary': (0xFF4F46E5, 0xFFEEF2FF),
    'step': (0xFF2563EB, 0xFFEFF6FF),
    'decision': (0xFFD97706, 0xFFFFFBEB),
    'warning': (0xFFDC2626, 0xFFFEF2F2),
    'output': (0xFF059669, 0xFFECFDF5),
    'accent': (0xFF0D9488, 0xFFF0FDFA),
  };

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

  static void _drawArrow(
    ui.Canvas canvas,
    double x1,
    double y1,
    double x2,
    double y2,
    int colorValue,
  ) {
    final paint = ui.Paint()
      ..color = ui.Color(colorValue)
      ..strokeWidth = 2.8;
    canvas.drawLine(ui.Offset(x1, y1), ui.Offset(x2, y2), paint);
    final ang = math.atan2(y2 - y1, x2 - x1);
    const head = 10.0;
    canvas.drawLine(
      ui.Offset(x2, y2),
      ui.Offset(
        x2 - head * math.cos(ang - 0.45),
        y2 - head * math.sin(ang - 0.45),
      ),
      paint,
    );
    canvas.drawLine(
      ui.Offset(x2, y2),
      ui.Offset(
        x2 - head * math.cos(ang + 0.45),
        y2 - head * math.sin(ang + 0.45),
      ),
      paint,
    );
  }

  static DiagramSpec _resolveSpec(TopicExplanation te) {
    if (te.diagramSpec != null && te.diagramSpec!.diagramType.isNotEmpty) {
      final spec = te.diagramSpec!;
      if (spec.beforeAfter == null && te.beforeAfterTable != null) {
        return DiagramSpec(
          diagramType: spec.diagramType,
          title: spec.title,
          caption: spec.caption,
          nodes: spec.nodes,
          edges: spec.edges,
          bars: spec.bars,
          beforeAfter: te.beforeAfterTable,
        );
      }
      return spec;
    }

    if (te.beforeAfterTable != null) {
      return DiagramSpec(
        diagramType: 'before_after',
        title: _trunc(te.topic, 54),
        caption: 'Transformation overview for ${te.topic}',
        beforeAfter: te.beforeAfterTable,
      );
    }

    final steps = te.workflowSteps.isNotEmpty
        ? te.workflowSteps.take(4).toList()
        : [
            te.simpleMeaning,
            te.howSpeakerExplained.isNotEmpty
                ? te.howSpeakerExplained
                : 'Apply core mechanism',
            te.realExample.isNotEmpty ? te.realExample : 'Verify outcome',
          ];
    final nodes = <DiagramNode>[];
    final edges = <DiagramEdge>[];
    for (var i = 0; i < steps.length; i++) {
      final s = steps[i];
      final colon = s.indexOf(':');
      final lbl = colon >= 0 ? s.substring(0, colon) : 'Step ${i + 1}';
      final sub = colon >= 0 ? s.substring(colon + 1) : s;
      nodes.add(
        DiagramNode(
          id: 'n$i',
          label: _trunc(lbl, 22),
          sublabel: _trunc(sub, 76),
          role: i == 0 ? 'input' : (i == steps.length - 1 ? 'output' : 'step'),
        ),
      );
      if (i > 0) edges.add(DiagramEdge(src: 'n${i - 1}', dst: 'n$i'));
    }
    return DiagramSpec(
      diagramType: 'pipeline',
      title: _trunc(te.topic, 54),
      caption: 'Concept flow for ${te.topic}',
      nodes: nodes,
      edges: edges,
    );
  }

  /// Validates PNG magic bytes, size, and pixel dimensions encoded in IHDR.
  static Future<bool> validatePngFile(File outFile) async {
    try {
      if (!await outFile.exists()) return false;
      final raw = await outFile.readAsBytes();
      if (raw.length < 2500) return false;
      if (raw[0] != 0x89 ||
          raw[1] != 0x50 ||
          raw[2] != 0x4E ||
          raw[3] != 0x47 ||
          raw[4] != 0x0D ||
          raw[5] != 0x0A ||
          raw[6] != 0x1A ||
          raw[7] != 0x0A) {
        return false;
      }
      final bd = ByteData.sublistView(raw, 16, 24);
      final w = bd.getUint32(0);
      final h = bd.getUint32(4);
      return w >= 400 && h >= 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _renderSpecPng(
    File outFile,
    TopicExplanation te,
    DiagramSpec spec,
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
      final dtype = (spec.diagramType.isEmpty ? 'pipeline' : spec.diagramType).toLowerCase();

      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, w, 90),
        ui.Paint()
          ..shader = ui.Gradient.linear(
            const ui.Offset(0, 0),
            const ui.Offset(w, 90),
            [ui.Color(dark), ui.Color(accent)],
          ),
      );

      const badgeMap = {
        'before_after': 'BEFORE vs AFTER TRANSFORMATION',
        'decision_tree': 'DECISION LOGIC & BRANCHING',
        'architecture': 'SYSTEM ARCHITECTURE & DATA FLOW',
        'data_flow': 'DATA FLOW DIAGRAM',
        'comparison': 'CONCEPT COMPARISON',
        'hierarchy': 'HIERARCHICAL STRUCTURE',
        'sequence': 'SEQUENCE & INTERACTION FLOW',
        'chart': 'QUANTITATIVE METRICS CHART',
        'ipo': 'INPUT -> PROCESS -> OUTPUT',
      };
      _drawText(
        canvas,
        badgeMap[dtype] ?? 'CONCEPT PROCESS FLOW',
        x: 36,
        y: 16,
        maxWidth: w - 72,
        fontSize: 13,
        colorValue: 0xFFCBD5E1,
        weight: ui.FontWeight.bold,
      );
      _drawText(
        canvas,
        _trunc(spec.title.isNotEmpty ? spec.title : te.topic, 58),
        x: 36,
        y: 38,
        maxWidth: w - 72,
        fontSize: 27,
        colorValue: 0xFFFFFFFF,
        weight: ui.FontWeight.bold,
        maxLines: 1,
      );

      // Core Intuition box
      final sumRect = ui.RRect.fromRectAndRadius(
        const ui.Rect.fromLTWH(36, 108, w - 72, 68),
        const ui.Radius.circular(10),
      );
      canvas.drawRRect(sumRect, ui.Paint()..color = ui.Color(tint));
      canvas.drawRRect(
        sumRect,
        ui.Paint()
          ..color = ui.Color(accent)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      _drawText(
        canvas,
        'Core Concept:',
        x: 52,
        y: 114,
        maxWidth: 200,
        fontSize: 13,
        colorValue: dark,
        weight: ui.FontWeight.bold,
      );
      _drawText(
        canvas,
        _trunc(te.simpleMeaning, 170),
        x: 52,
        y: 134,
        maxWidth: w - 104,
        fontSize: 13.5,
        colorValue: 0xFF1E293B,
        maxLines: 2,
      );

      if (dtype == 'before_after' && spec.beforeAfter != null) {
        final ba = spec.beforeAfter!;
        final inRows = [
          if (ba.beforeHeaders.isNotEmpty) ba.beforeHeaders,
          ...ba.beforeRows,
        ];
        final outRows = [
          if (ba.afterHeaders.isNotEmpty) ba.afterHeaders,
          ...ba.afterRows,
        ];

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
            _trunc(titleTxt, 34),
            x: tx,
            y: ty - 28,
            maxWidth: tw,
            fontSize: 15,
            colorValue: hdrColor,
            weight: ui.FontWeight.bold,
          );
          if (rows.isEmpty) return;
          final rowH = math.min(46.0, 220.0 / math.max(1, rows.length));
          final cols = math.max(1, rows.first.length);
          final cw = tw / cols;
          for (var r = 0; r < math.min(6, rows.length); r++) {
            final ry = ty + r * rowH;
            for (var c = 0; c < cols; c++) {
              final cell = c < rows[r].length ? rows[r][c] : '';
              final rx = tx + c * cw;
              final rect = ui.Rect.fromLTWH(rx, ry, cw, rowH);
              canvas.drawRect(
                rect,
                ui.Paint()
                  ..color = ui.Color(
                    r == 0 ? hdrColor : (r.isOdd ? 0xFFEEF2FF : 0xFFFFFFFF),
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
                _trunc(cell, 18),
                x: rx + 8,
                y: ry + rowH * 0.28,
                maxWidth: cw - 16,
                fontSize: 13,
                colorValue: r == 0 ? 0xFFFFFFFF : 0xFF0F172A,
                weight: r == 0 ? ui.FontWeight.bold : ui.FontWeight.normal,
                maxLines: 1,
              );
            }
          }
        }

        drawTable(42, 244, 395, inRows, ba.beforeTitle, 0xFF334155);
        drawTable(w - 437, 244, 395, outRows, ba.afterTitle, accent);

        final midRect = ui.RRect.fromRectAndRadius(
          const ui.Rect.fromLTWH(458, 282, w - 916, 84),
          const ui.Radius.circular(12),
        );
        canvas.drawRRect(midRect, ui.Paint()..color = ui.Color(dark));
        _drawText(
          canvas,
          _trunc(ba.operationLabel, 38),
          x: 468,
          y: 302,
          maxWidth: w - 936,
          fontSize: 14,
          colorValue: 0xFFFFFFFF,
          weight: ui.FontWeight.bold,
          align: ui.TextAlign.center,
          maxLines: 2,
        );
        _drawArrow(canvas, 438, 324, 456, 324, accent);
        _drawArrow(canvas, w - 456, 324, w - 438, 324, accent);
      } else if (spec.edges.isNotEmpty &&
          !{'before_after','chart','comparison'}.contains(dtype)) {
        final nodes = {for (final node in spec.nodes) node.id: node.label};
        if (spec.edges.length > 6 || spec.edges.any((e) =>
            !nodes.containsKey(e.src) || !nodes.containsKey(e.dst))) {
          return false;
        }
        final rowHeight = 326.0 / spec.edges.length;
        for (var index = 0; index < spec.edges.length; index++) {
          final edge = spec.edges[index];
          final y = 196.0 + rowHeight * (index + .5);
          void drawNode(double x, String text) {
            final rect = ui.Rect.fromLTWH(x,y-24,360,48);
            canvas.drawRRect(ui.RRect.fromRectAndRadius(rect,const ui.Radius.circular(9)),
                ui.Paint()..color=const ui.Color(0xFFE3F2F1));
            _drawText(canvas,text,x:x+8,y:y-12,maxWidth:344,fontSize:19,
                colorValue:0xFF143D48,align:ui.TextAlign.center,maxLines:2);
          }
          drawNode(46,nodes[edge.src]!);
          drawNode(794,nodes[edge.dst]!);
          _drawArrow(canvas,412,y+9,788,y+9,0xFF146D72);
          _drawText(canvas,edge.label,x:418,y:y-23,maxWidth:364,fontSize:17,
              colorValue:0xFF146D72,align:ui.TextAlign.center,maxLines:1);
        }
      } else if (dtype == 'decision_tree' && spec.nodes.length >= 3) {
        void drawCard(double x, double y, double bw, double bh, DiagramNode node) {
          final (cBorder, _) = _roleColors[node.role] ?? (accent, 0xFFFFFFFF);
          final card = ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(x, y, bw, bh),
            const ui.Radius.circular(12),
          );
          canvas.drawRRect(card, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
          canvas.drawRRect(
            card,
            ui.Paint()
              ..color = ui.Color(cBorder)
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 2.0,
          );
          canvas.drawRect(
            ui.Rect.fromLTWH(x, y, bw, 34),
            ui.Paint()..color = ui.Color(cBorder),
          );
          _drawText(
            canvas,
            _trunc(node.label, 24),
            x: x + 10,
            y: y + 8,
            maxWidth: bw - 20,
            fontSize: 14,
            colorValue: 0xFFFFFFFF,
            weight: ui.FontWeight.bold,
            maxLines: 1,
          );
          _drawText(
            canvas,
            _trunc(node.sublabel.isNotEmpty ? node.sublabel : node.label, 110),
            x: x + 12,
            y: y + 42,
            maxWidth: bw - 24,
            fontSize: 13,
            colorValue: 0xFF1E293B,
            maxLines: 4,
          );
        }

        drawCard(44, 284, 260, 128, spec.nodes[0]);
        drawCard(380, 284, 290, 128, spec.nodes[1]);
        _drawArrow(canvas, 306, 348, 378, 348, accent);

        drawCard(770, 204, 386, 128, spec.nodes[2]);
        _drawArrow(canvas, 672, 320, 768, 268, 0xFF059669);
        _drawText(
          canvas,
          'Yes / Pass',
          x: 678,
          y: 264,
          maxWidth: 90,
          fontSize: 12,
          colorValue: 0xFF059669,
          weight: ui.FontWeight.bold,
        );

        if (spec.nodes.length > 3) {
          drawCard(770, 368, 386, 128, spec.nodes[3]);
          _drawArrow(canvas, 672, 376, 768, 432, 0xFFDC2626);
          _drawText(
            canvas,
            'Else / Fix',
            x: 678,
            y: 418,
            maxWidth: 90,
            fontSize: 12,
            colorValue: 0xFFDC2626,
            weight: ui.FontWeight.bold,
          );
        }
      } else if (dtype == 'chart' && spec.bars.isNotEmpty) {
        final bars = spec.bars.take(5).toList();
        var maxV = 1.0;
        for (final b in bars) {
          if (b.value.abs() > maxV) maxV = b.value.abs();
        }
        final rowH = math.min(52.0, 280.0 / math.max(1, bars.length));
        const startY = 224.0;
        const barLeft = 290.0;
        const barMaxW = w - barLeft - 180.0;
        for (var bi = 0; bi < bars.length; bi++) {
          final b = bars[bi];
          final by = startY + bi * (rowH + 10);
          final (cHex, _, _) = _palette[(idx + bi) % _palette.length];
          _drawText(
            canvas,
            _trunc(b.label, 24),
            x: 44,
            y: by + rowH * 0.25,
            maxWidth: 234,
            fontSize: 14,
            colorValue: 0xFF0F172A,
            weight: ui.FontWeight.bold,
            align: ui.TextAlign.right,
            maxLines: 1,
          );
          final bw = math.max(28.0, barMaxW * (b.value.abs() / maxV));
          canvas.drawRRect(
            ui.RRect.fromRectAndRadius(
              ui.Rect.fromLTWH(barLeft, by + 6, bw, rowH - 12),
              const ui.Radius.circular(8),
            ),
            ui.Paint()..color = ui.Color(cHex),
          );
          final valS = b.value == b.value.roundToDouble()
              ? '${b.value.toInt()}'
              : b.value.toStringAsFixed(1);
          _drawText(
            canvas,
            '$valS ${b.unit}'.trim(),
            x: barLeft + bw + 12,
            y: by + rowH * 0.25,
            maxWidth: 140,
            fontSize: 13.5,
            colorValue: 0xFF1E293B,
            weight: ui.FontWeight.bold,
            maxLines: 1,
          );
        }
      } else if (dtype == 'comparison' && spec.nodes.length >= 2) {
        for (var ci = 0; ci < 2; ci++) {
          final node = spec.nodes[ci];
          final bx = ci == 0 ? 44.0 : w / 2 + 16;
          final cw = w / 2 - 60;
          final cHex = ci == 0 ? 0xFF2563EB : 0xFF0D9488;
          final rRect = ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(bx, 206, cw, 286),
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
            ui.Rect.fromLTWH(bx, 206, cw, 44),
            ui.Paint()..color = ui.Color(cHex),
          );
          _drawText(
            canvas,
            _trunc(node.label, 32),
            x: bx + 14,
            y: 218,
            maxWidth: cw - 28,
            fontSize: 16,
            colorValue: 0xFFFFFFFF,
            weight: ui.FontWeight.bold,
            maxLines: 1,
          );
          _drawText(
            canvas,
            _trunc(node.sublabel, 220),
            x: bx + 16,
            y: 266,
            maxWidth: cw - 32,
            fontSize: 14,
            colorValue: 0xFF1E293B,
            maxLines: 8,
          );
        }
      } else if (dtype == 'hierarchy' && spec.nodes.length >= 2) {
        final root = spec.nodes.first;
        final children = spec.nodes.skip(1).take(4).toList();
        const rx = w / 2 - 210;
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(
            const ui.Rect.fromLTWH(rx, 202, 420, 74),
            const ui.Radius.circular(12),
          ),
          ui.Paint()..color = ui.Color(dark),
        );
        _drawText(
          canvas,
          _trunc(root.label, 34),
          x: rx + 12,
          y: 226,
          maxWidth: 396,
          fontSize: 16,
          colorValue: 0xFFFFFFFF,
          weight: ui.FontWeight.bold,
          align: ui.TextAlign.center,
          maxLines: 1,
        );
        final nC = children.length;
        const gap = 28.0;
        final cw = (w - 84 - (nC - 1) * gap) / nC;
        final conn = ui.Paint()
          ..color = ui.Color(accent)
          ..strokeWidth = 2.2;
        canvas.drawLine(const ui.Offset(w / 2, 276), const ui.Offset(w / 2, 306), conn);
        if (nC > 1) {
          canvas.drawLine(
            ui.Offset(42 + cw / 2, 306),
            ui.Offset(w - 42 - cw / 2, 306),
            conn,
          );
        }
        for (var ci = 0; ci < nC; ci++) {
          final ch = children[ci];
          final cx = 42 + ci * (cw + gap);
          canvas.drawLine(
            ui.Offset(cx + cw / 2, 306),
            ui.Offset(cx + cw / 2, 330),
            conn,
          );
          final (cHex, _, dHex) = _palette[(idx + ci) % _palette.length];
          final chCard = ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(cx, 330, cw, 165),
            const ui.Radius.circular(10),
          );
          canvas.drawRRect(chCard, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
          canvas.drawRRect(
            chCard,
            ui.Paint()
              ..color = ui.Color(cHex)
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 1.8,
          );
          canvas.drawRect(
            ui.Rect.fromLTWH(cx, 330, cw, 34),
            ui.Paint()..color = ui.Color(dHex),
          );
          _drawText(
            canvas,
            _trunc(ch.label, 24),
            x: cx + 10,
            y: 338,
            maxWidth: cw - 20,
            fontSize: 13.5,
            colorValue: 0xFFFFFFFF,
            weight: ui.FontWeight.bold,
            maxLines: 1,
          );
          _drawText(
            canvas,
            _trunc(ch.sublabel, 120),
            x: cx + 10,
            y: 374,
            maxWidth: cw - 20,
            fontSize: 13,
            colorValue: 0xFF1E293B,
            maxLines: 5,
          );
        }
      } else {
        final nodes = spec.nodes.isNotEmpty
            ? spec.nodes.take(4).toList()
            : [
                const DiagramNode(
                  id: 'i',
                  label: 'Input',
                  sublabel: 'Prepare initial state',
                  role: 'input',
                ),
                DiagramNode(
                  id: 'p',
                  label: 'Core Mechanism',
                  sublabel: _trunc(
                    te.howSpeakerExplained.isNotEmpty
                        ? te.howSpeakerExplained
                        : te.simpleMeaning,
                    90,
                  ),
                  role: 'primary',
                ),
                DiagramNode(
                  id: 'o',
                  label: 'Verified Output',
                  sublabel: _trunc(
                    te.expectedResult.isNotEmpty
                        ? te.expectedResult
                        : (te.keyTakeaway.isNotEmpty ? te.keyTakeaway : 'Reliable result'),
                    90,
                  ),
                  role: 'output',
                ),
              ];
        final nNodes = nodes.length;
        const marginX = 42.0;
        const gap = 42.0;
        final boxW = (w - 2 * marginX - (nNodes - 1) * gap) / nNodes;
        const boxH = 265.0;
        const topY = 216.0;
        for (var i = 0; i < nNodes; i++) {
          final node = nodes[i];
          final sx = marginX + i * (boxW + gap);
          final (hdrHex, _) = _roleColors[node.role] ?? (accent, tint);
          final card = ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(sx, topY, boxW, boxH),
            const ui.Radius.circular(12),
          );
          canvas.drawRRect(card, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
          canvas.drawRRect(
            card,
            ui.Paint()
              ..color = ui.Color(hdrHex)
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 2.0,
          );
          canvas.drawRect(
            ui.Rect.fromLTWH(sx, topY, boxW, 40),
            ui.Paint()..color = ui.Color(hdrHex),
          );
          _drawText(
            canvas,
            _trunc(node.label, 24),
            x: sx + 10,
            y: topY + 11,
            maxWidth: boxW - 20,
            fontSize: 14,
            colorValue: 0xFFFFFFFF,
            weight: ui.FontWeight.bold,
            maxLines: 1,
          );
          _drawText(
            canvas,
            _trunc(node.sublabel.isNotEmpty ? node.sublabel : node.label, 170),
            x: sx + 14,
            y: topY + 52,
            maxWidth: boxW - 28,
            fontSize: 13.5,
            colorValue: 0xFF1E293B,
            maxLines: 8,
          );
          if (i < nNodes - 1) {
            _drawArrow(
              canvas,
              sx + boxW + 4,
              topY + boxH * 0.5,
              sx + boxW + gap - 6,
              topY + boxH * 0.5,
              accent,
            );
          }
        }
      }

      // Worked Example & Outcome footer
      final exRect = ui.RRect.fromRectAndRadius(
        const ui.Rect.fromLTWH(36, 520, w - 72, 126),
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
        'Worked Example & Outcome:',
        x: 52,
        y: 528,
        maxWidth: 260,
        fontSize: 14,
        colorValue: 0xFF0F766E,
        weight: ui.FontWeight.bold,
      );
      final footerTxt = te.realExample.isNotEmpty
          ? te.realExample
          : (te.expectedResult.isNotEmpty
              ? te.expectedResult
              : (spec.caption.isNotEmpty ? spec.caption : te.howSpeakerExplained));
      _drawText(
        canvas,
        _trunc(footerTxt, 260),
        x: 52,
        y: 552,
        maxWidth: w - 104,
        fontSize: 13.5,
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

  static Future<bool> _renderTopicPngWithRetry(
    File outFile,
    TopicExplanation te,
    int idx,
  ) async {
    final spec = _resolveSpec(te);
    if (spec.diagramType.toLowerCase() == 'none') return false;

    if (await _renderSpecPng(outFile, te, spec, idx) &&
        await validatePngFile(outFile)) {
      return true;
    }
    if (spec.edges.isNotEmpty) return false;

    final ipoSpec = DiagramSpec(
      diagramType: 'ipo',
      title: _trunc(te.topic, 54),
      caption: 'Simplified input-process-output flow for ${te.topic}',
      nodes: [
        const DiagramNode(
          id: 'in',
          label: 'Input',
          sublabel: 'Clean source data or request',
          role: 'input',
        ),
        DiagramNode(
          id: 'proc',
          label: 'Core Rule',
          sublabel: _trunc(te.simpleMeaning, 80),
          role: 'primary',
        ),
        DiagramNode(
          id: 'out',
          label: 'Expected Output',
          sublabel: _trunc(
            te.expectedResult.isNotEmpty ? te.expectedResult : 'Verified result',
            80,
          ),
          role: 'output',
        ),
      ],
      edges: const [
        DiagramEdge(src: 'in', dst: 'proc'),
        DiagramEdge(src: 'proc', dst: 'out'),
      ],
    );

    if (await _renderSpecPng(outFile, te, ipoSpec, idx) &&
        await validatePngFile(outFile)) {
      return true;
    }
    if (await outFile.exists()) {
      await outFile.delete();
    }
    return false;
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
    final spec = _resolveSpec(te);
    final labels = {for (final node in spec.nodes) node.id: node.label};
    if (spec.edges.isNotEmpty &&
        spec.edges.every((edge) => labels.containsKey(edge.src) && labels.containsKey(edge.dst)) &&
        !{'before_after', 'comparison', 'chart'}.contains(spec.diagramType)) {
      final height = 75 + 94 * spec.edges.length;
      final svg = StringBuffer('<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="$height" viewBox="0 0 1000 $height">'
          '<rect width="100%" height="100%" fill="white"/>'
          '<g font-family="sans-serif" text-anchor="middle" fill="${hex(dark)}">'
          '<text x="500" y="35" font-size="23">${_esc(spec.title)}</text>');
      void label(String value, int x, int y) {
        final lines = <String>[];
        for (final word in value.split(RegExp(r'\s+'))) {
          if (lines.isEmpty || lines.last.length + word.length >= 28) {
            lines.add(word);
          } else {
            lines[lines.length - 1] += ' $word';
          }
        }
        for (var j = 0; j < lines.length; j++) {
          final baseline = y + 18 * j - 9 * (lines.length - 1);
          svg.write('<text x="$x" y="$baseline" font-size="17">${_esc(lines[j])}</text>');
        }
      }
      for (var i = 0; i < spec.edges.length; i++) {
        final edge = spec.edges[i], y = 95 + i * 94;
        for (final x in [16, 680]) {
          svg.write('<rect x="$x" y="${y-30}" width="304" height="64" rx="8" fill="${hex(tint)}" stroke="${hex(accent)}"/>');
        }
        svg.write('<path d="M320 ${y+17} H676 m-10 -5 l10 5 -10 5" fill="none" stroke="${hex(accent)}" stroke-width="2"/>');
        label(labels[edge.src]!, 168, y+6);
        label(edge.label, 500, y-6);
        label(labels[edge.dst]!, 832, y+6);
      }
      await outFile.writeAsString('$svg</g></svg>');
      return;
    }
    final steps = spec.nodes.isNotEmpty
        ? spec.nodes
            .take(4)
            .map((n) => n.sublabel.isNotEmpty ? n.sublabel : n.label)
            .toList()
        : (te.workflowSteps.isNotEmpty
            ? te.workflowSteps.take(4).toList()
            : [te.simpleMeaning]);
    final bw = ((1120 - (steps.length - 1) * 24) / math.max(1, steps.length)).floor();
    final boxes = StringBuffer();
    for (var i = 0; i < steps.length; i++) {
      final x = 40 + i * (bw + 24);
      boxes
        ..writeln('<rect x="$x" y="210" width="$bw" height="240" rx="12" fill="#FFFFFF" stroke="${hex(accent)}" stroke-width="2"/>')
        ..writeln('<rect x="$x" y="210" width="$bw" height="38" rx="8" fill="${hex(dark)}"/>')
        ..writeln('<text x="${x + 14}" y="235" fill="#FFFFFF" font-family="sans-serif" font-size="14" font-weight="bold">Stage ${i + 1}</text>')
        ..writeln('<text x="${x + 14}" y="274" fill="#1E293B" font-family="sans-serif" font-size="13">${_esc(_trunc(steps[i], 60))}</text>');
    }
    final svg = '''<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="680" viewBox="0 0 1200 680">
<rect width="1200" height="680" fill="#F8FAFC"/>
<rect width="1200" height="92" fill="${hex(dark)}"/>
<text x="36" y="60" fill="#FFFFFF" font-family="sans-serif" font-size="26" font-weight="bold">${_esc(_trunc(spec.title.isNotEmpty ? spec.title : te.topic, 54))}</text>
<rect x="36" y="112" width="1128" height="76" rx="10" fill="${hex(tint)}" stroke="${hex(accent)}"/>
<text x="52" y="156" fill="#0F172A" font-family="sans-serif" font-size="15">${_esc(_trunc(te.simpleMeaning, 115))}</text>
${boxes.toString()}
<rect x="36" y="500" width="1128" height="120" rx="10" fill="#F0FDFA" stroke="#0F766E"/>
<text x="52" y="554" fill="#0F172A" font-family="sans-serif" font-size="15">Example: ${_esc(_trunc(te.realExample.isNotEmpty ? te.realExample : te.expectedResult, 110))}</text>
</svg>
''';
    await outFile.writeAsString(svg);
  }

  static Future<bool> _savePng(Uint8List bytes, File file) async {
    try {
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        try {
          final desc = await ui.ImageDescriptor.encoded(buffer);
          try {
            if (math.min(desc.width,desc.height)<80 || math.max(desc.width,desc.height)<200 || desc.width*desc.height>16000000) return false;
            final codec = await desc.instantiateCodec();
            try {
              final img = (await codec.getNextFrame()).image;
              try {
                final png = await img.toByteData(format: ui.ImageByteFormat.png);
                if (png == null) return false;
                await file.writeAsBytes(png.buffer.asUint8List(png.offsetInBytes,png.lengthInBytes));
              } finally { img.dispose(); }
            } finally { codec.dispose(); }
          } finally { desc.dispose(); }
        } finally { buffer.dispose(); }
      return true;
    } on Exception {
      return false;
    }
  }

  static Future<File?> _localIllustration(String prompt, Directory dir) async {
    final file = File('${dir.path}/local_${sha256.convert(utf8.encode(prompt))}.png');
    if (await file.exists()) return file;
    final client = HttpClient()..findProxy = ((_) => 'DIRECT')
                               ..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.postUrl(Uri.parse('http://127.0.0.1:7860/sdapi/v1/txt2img'));
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'prompt':prompt,'steps':12,'width':768,'height':512,'batch_size':1,'n_iter':1}));
      final response = await req.close().timeout(const Duration(seconds: 45));
      if (response.statusCode != 200) return null;
      final body = BytesBuilder();
      await for (final chunk in response.timeout(const Duration(seconds: 8))) {
        if (body.length + chunk.length > 16000000) return null;
        body.add(chunk);
      }
      final data = jsonDecode(utf8.decode(body.takeBytes()));
      final images = data['images'];
      if (images is! List || images.isEmpty || images.first is! String) return null;
      return await _savePng(base64Decode(images.first),file) ? file : null;
    } finally {
      client.close(force:true);
    }
  }

  static Future<Uint8List> _readImageResponse(http.Client client, Uri uri, int limit) async {
      final req = http.Request('GET', uri)..followRedirects = false;
      req.headers['User-Agent'] = 'EchoNote/1.0.3 (github.com/VENKATESH7569/EchoNote)';
      final res = await client.send(req).timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) throw const FormatException('Image provider unavailable');
      final body = BytesBuilder();
      await for (final chunk in res.stream.timeout(const Duration(seconds: 5))) {
        if (body.length + chunk.length > limit) throw const FormatException('Image too large');
        body.add(chunk);
      }
      return body.takeBytes();
    }

  static Future<({File file, String relPath, String caption})?> _documentationFigure(
      Map figure, Directory directory) async {
    final filename = figure['filename'] as String;
    final slug = figure['slug'];
    final page = figure['page'] is String ? Uri.parse(figure['page'] as String)
        : Uri.https('learn.microsoft.com', '/en-us/power-query/$slug');
    final image = page.resolve(figure['asset'] as String? ?? 'media/$slug/$filename');
    const publishers = {'learn.microsoft.com':'Microsoft Learn', 'help.tableau.com':'Tableau Help',
      'code.visualstudio.com':'Visual Studio Code documentation', 'support.microsoft.com':'Microsoft Support'};
    if (page.scheme != 'https' || !publishers.containsKey(page.host) ||
        image.origin != page.origin) {
      return null;
    }
    final file = File('${directory.path}/docs_$filename');
    final client = http.Client();
    try {
      if (!await file.exists() && !await _savePng(await _readImageResponse(client, image, 12000000), file)) {
        return null;
      }
      return (file: file, relPath: 'diagrams/docs_$filename', caption: "${figure['caption']} Publisher screenshot with its own sample data. Source: ${publishers[page.host]}. $page");
    } on Exception {
      return null;
    } finally {
      client.close();
    }
  }

  static Future<({File file, String relPath, String caption})?> _commonsImage(
      String term, Directory dir, String meaning, String brief) async {
    final stem = 'commons_${sha256.convert(utf8.encode('$term\n$brief'))}';
    final file = File('${dir.path}/$stem.png');
    final meta = File('${dir.path}/$stem.txt');
    final client = http.Client();
    try {
      if (await file.exists() && await meta.exists()) {
        return (file: file, relPath: 'diagrams/$stem.png', caption: '$meaning — ${await meta.readAsString()}');
      }
      final query = Uri.https('commons.wikimedia.org', '/w/api.php', {
        'action':'query','format':'json','generator':'search','gsrsearch':term,
        'gsrnamespace':'6','gsrlimit':'4','prop':'imageinfo','iiprop':'url|extmetadata','iiurlwidth':'960',
      });
      final data = jsonDecode(utf8.decode(await _readImageResponse(client, query, 200000)));
      final pages = (data['query']?['pages'] as Map?)?.values.toList() ?? [];
      pages.sort((a,b) => ((a['index'] as int?) ?? 999).compareTo((b['index'] as int?) ?? 999));
      final words = RegExp(r'[\p{L}\p{N}]+', unicode: true);
      Set<String> tokens(String text) => words.allMatches(text.toLowerCase())
          .map((match) => match.group(0)!).toSet();
      final subject = tokens(term)..removeAll({'a','the','of','and','diagram','illustration','photo','image'});
      for (final page in pages) {
        final title = tokens(page['title']?.toString() ?? '');
        if (subject.isNotEmpty && title.intersection(subject).length * 2 < subject.length) continue;
        final candidates = page['imageinfo'];
        if (candidates is! List || candidates.isEmpty) continue;
        final info = candidates.first;
        if (brief.isNotEmpty) {
          final cues = tokens(brief).difference(subject)..removeAll(
              {'educational','illustration','conceptual','image','diagram','showing','shows','draw','the','and','with','for','from','its','into','how','text','labels'});
          final description = (info['extmetadata']?['ImageDescription']?['value'] ?? '').toString().replaceAll(RegExp('<[^>]+>'),' ');
          if (!cues.any({...title, ...tokens(description)}.contains)) continue;
        }
        final license = info['extmetadata']?['LicenseShortName']?['value'] ?? '';
        if (!RegExp(r'^(CC0|Public domain|CC BY(-SA)? [1-4]\.0)$').hasMatch(license)) continue;
        final uri = Uri.tryParse(info['thumburl'] ?? '');
        if (uri == null || uri.scheme != 'https' || uri.authority != 'upload.wikimedia.org') continue;
        try {
          final bytes = await _readImageResponse(client, uri, 5000000);
          if (!await _savePng(bytes, file)) continue;
        } on Exception {
          continue;
        }
        final artist = (info['extmetadata']?['Artist']?['value'] ?? '').toString().replaceAll(RegExp('<[^>]+>'),'');
        final credit = "${page['title']}, $artist, $license. ${info['descriptionurl']}";
        await meta.writeAsString(credit);
        return (file:file, relPath:'diagrams/$stem.png', caption:'$meaning — $credit');
      }
    } on Exception {
      return null;
    } finally { client.close(); }
    return null;
  }

  /// Generates validated DiagramSpec PNG/SVG visuals per topic (respecting 'none' or includeDiagrams=false).
  static Future<List<({File file, String relPath, String caption})>> generateTopicVisuals({
    required Directory targetDir,
    required String title,
    required List<TopicExplanation> topics,
    Map<int, ({File file, String relPath, String caption})>? supplemental,
    String publicImageTerms = '',
    bool includeDiagrams = true,
    bool includeScreenshots = true,
    bool illustrateSteps = false,
    void Function(String)? onProgress,
  }) async {
    if (!includeDiagrams) return [];
    if (onProgress != null) {
      try {
        onProgress('Creating diagrams...');
      } catch (_) {}
    }

    final diagDir = Directory('${targetDir.path}${Platform.pathSeparator}diagrams');
    if (!await diagDir.exists()) {
      await diagDir.create(recursive: true);
    }

    final terms = publicImageTerms.split(',').map((s) => s.trim())
        .where((s) => s.length >= 2 && s.length <= 100).toSet().toList()..sort((a,b) => b.length.compareTo(a.length));
    final used = <String>{};
    var localRequests = 0;
    final referenceTime = Stopwatch()..start();
    final figures = {for (final row in await loadStudyReferences())
      if (row['figure'] is Map) row['title'] as String: row['figure'] as Map};
    final vocabulary = await loadPublicImageTopics();
    final items = topics;
    final out = <({File file, String relPath, String caption})>[];
    for (var i = 0; i < items.length; i++) {
      var te = items[i];
      final idx = i + 1;
      final hasWorkflow = (te.diagramSpec != null && te.diagramSpec!.diagramType != 'none') ||
          (illustrateSteps && te.workflowSteps.length >= 2);
      if (includeScreenshots && used.length < 8 && referenceTime.elapsed < const Duration(seconds: 105)) {
        final matched = terms.where((term) => !used.contains(term) &&
            RegExp('(?:^|[^\\w])${RegExp.escape(term)}(?:\$|[^\\w])',caseSensitive:false).hasMatch(te.topic));
        final candidate = figures.containsKey(te.topic) ? null : matched.isNotEmpty ? matched.first
            : te.illustrationBrief.isEmpty ? null : publicImageTopic(te.topic, vocabulary);
        if (candidate != null && !used.contains(candidate)) {
          final term = candidate;
          used.add(term);
          final ref = await _commonsImage(term,diagDir,te.simpleMeaning,te.illustrationBrief);
          if (ref != null) {
            if (supplemental == null || !hasWorkflow) {
              out.add(ref);
              continue;
            }
            supplemental[i] = ref;
          } else {
            onProgress?.call('No reusable image found for $term. Checking local diagrams.');
          }
        }
      }
      final figure = figures[te.topic];
      if (includeScreenshots && te.teaching['show_interface'] != false && figure != null && !(supplemental?.containsKey(i) ?? false) &&
          referenceTime.elapsed < const Duration(seconds: 105)) {
        final ref = await _documentationFigure(figure, diagDir);
        if (ref != null) {
          if (supplemental == null || !hasWorkflow) {
            out.add(ref);
            continue;
          }
          supplemental[i] = ref;
        }
      }
      if (!(supplemental?.containsKey(i) ?? false) && localRequests < 8 &&
          referenceTime.elapsed < const Duration(seconds: 105) && te.illustrationBrief.trim().isNotEmpty) {
        localRequests++;
        try {
          final file = await _localIllustration(te.illustrationBrief,diagDir);
          if (file != null) {
            final ref = (file:file, relPath:'diagrams/${file.uri.pathSegments.last}', caption:'${te.simpleMeaning} — Locally generated illustration');
            if (supplemental == null || !hasWorkflow) {
              out.add(ref);
              continue;
            }
            supplemental[i] = ref;
          }
        } on Exception {
          localRequests = 8;
          onProgress?.call('Local illustration service unavailable. Checking local diagrams.');
        }
      }
      var spec = _resolveSpec(te);
      if (illustrateSteps && spec.diagramType == 'none' && te.realExample.isNotEmpty && te.expectedResult.isNotEmpty) {
        spec = DiagramSpec(diagramType:'process',title:te.topic,caption:'Worked example',
          nodes:[DiagramNode(id:'input',label:te.realExample), DiagramNode(id:'output',label:te.expectedResult)],
          edges:[DiagramEdge(src:'input',dst:'output',label:te.topic)]);
        te = TopicExplanation.fromJson({...te.toJson(),'diagramSpec':spec.toJson()});
      }
      final generic = spec.nodes.isNotEmpty && spec.nodes.every((n) =>
          RegExp(r'^(identify the input|prepare input|apply the transformation|apply core rule|verify the output|validate state|input|output)$', caseSensitive: false).hasMatch(n.label.trim()));
      if (generic || spec.diagramType.toLowerCase() == 'none') {
        out.add((
          file: File('${diagDir.path}${Platform.pathSeparator}__none_$idx.skip'),
          relPath: '',
          caption: '',
        ));
        continue;
      }

      final pngFile = File('${diagDir.path}${Platform.pathSeparator}topic_$idx.png');
      final svgFile = File('${diagDir.path}${Platform.pathSeparator}topic_$idx.svg');
      await _writeTopicSvg(svgFile, te, i);
      final okPng = await _renderTopicPngWithRetry(pngFile, te, i);
      final primaryFile = okPng ? pngFile : svgFile;
      final relPath = okPng ? 'diagrams/topic_$idx.png' : 'diagrams/topic_$idx.svg';
      final caption = spec.caption.isNotEmpty
          ? spec.caption
          : 'Visual Diagram — ${te.topic}';
      out.add((file: primaryFile, relPath: relPath, caption: caption));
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

    );
    final valid = list.where((v) => v.relPath.isNotEmpty).toList();
    final first = valid.isNotEmpty ? valid.first.relPath : 'diagrams/topic_1.png';
    final second = valid.length > 1 ? valid[1].relPath : first;
    return (workflowImageRel: first, speakerImageRel: second);
  }
}
