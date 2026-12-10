import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/meeting_models.dart';
import 'guide_manuscript.dart';

class PdfExporter {
  static Future<void> writeExplanationPdf({
    required File outFile,
    required String title,
    required String overview,
    required MeetingAnalysisResult analysis,
    required DocGenOptions options,
    required List<({File file, String caption})> topicImages,
    List<GuideBlock>? manuscript,
    void Function(String)? onProgress,
  }) async {
    onProgress?.call('Formatting illustrated PDF');
    final regularData = await rootBundle.load(
      'assets/guide_fonts/Roboto-Regular.ttf',
    );
    final boldData = await rootBundle.load(
      'assets/guide_fonts/Roboto-Medium.ttf',
    );
    final blocks =
        manuscript ??
        await buildManuscript(title, overview, analysis, options, topicImages);
    await Isolate.run(
      () => _render(outFile, title, blocks, regularData, boldData),
    );
  }

  static Future<void> _render(
    File outFile,
    String title,
    List<GuideBlock> blocks,
    ByteData regularData,
    ByteData boldData,
  ) async {
    final font = pw.Font.ttf(regularData);
    final bold = pw.Font.ttf(boldData);
    final pdf = pw.Document(
      title: title,
      theme: pw.ThemeData.withFont(base: font, bold: bold),
    );
    final chapters = <pw.Widget>[];
    void heading(String s, double size) => chapters.add(
      pw.Padding(
        padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
        child: pw.Text(
          s,
          style: pw.TextStyle(
            fontSize: size,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.teal900,
          ),
        ),
      ),
    );
    void para(String text) {
      if (text.trim().isNotEmpty) {
        chapters.add(
          pw.Paragraph(text: text, style: const pw.TextStyle(fontSize: 11)),
        );
      }
    }

    void table(List<String> labels, List<List<String>> rows) {
      if (labels.isEmpty || rows.isEmpty) return;
      chapters.add(
        pw.TableHelper.fromTextArray(
          headers: labels,
          data: rows,
          headerDecoration: const pw.BoxDecoration(color: PdfColors.teal100),
          cellStyle: const pw.TextStyle(fontSize: 10),
          border: null,
        ),
      );
    }

    for (final block in blocks) {
      switch (block.kind) {
        case 'h1':
          heading(block.text, 26);
        case 'h2':
          heading(block.text, 20);
        case 'h3':
          heading(block.text, 13);
        case 'table':
          table(block.rows.first, block.rows.skip(1).toList());
        case 'code':
          for (final line in block.text.split('\n')) {
            chapters.add(
              pw.Text(line, style: const pw.TextStyle(fontSize: 10)),
            );
          }
        case 'image':
          final file = File(block.text);
          chapters.add(
            file.path.endsWith('.svg')
                ? pw.SvgImage(svg: await file.readAsString(), height: 170)
                : pw.Image(
                    pw.MemoryImage(await file.readAsBytes()),
                    height: 170,
                    fit: pw.BoxFit.contain,
                  ),
          );
        default:
          para(block.text);
      }
    }
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        maxPages: 10000,
        margin: const pw.EdgeInsets.all(42),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'EchoNote   ${ctx.pageNumber} / ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        ),
        build: (_) => chapters,
      ),
    );
    final temporary = File(
      '${outFile.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsBytes(await pdf.save(), flush: true);
      await temporary.rename(outFile.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
