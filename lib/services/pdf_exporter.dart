import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/meeting_models.dart';

class PdfExporter {
  static Future<void> writeExplanationPdf({
    required File outFile,
    required String title,
    required String overview,
    required MeetingAnalysisResult analysis,
    required DocGenOptions options,
    required List<({File file, String caption})> topicImages,
    void Function(String)? onProgress,
  }) async {
    onProgress?.call('Formatting illustrated PDF');
    final regularData = await rootBundle.load(
      'assets/guide_fonts/Roboto-Regular.ttf',
    );
    final boldData = await rootBundle.load(
      'assets/guide_fonts/Roboto-Medium.ttf',
    );
    await Isolate.run(
      () => _render(
        outFile,
        title,
        overview,
        analysis,
        options,
        topicImages,
        regularData,
        boldData,
      ),
    );
  }

  static Future<void> _render(
    File outFile,
    String title,
    String overview,
    MeetingAnalysisResult analysis,
    DocGenOptions options,
    List<({File file, String caption})> topicImages,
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

    void section(String label, Iterable<String> values) {
      final rows = values.where((s) => s.trim().isNotEmpty).toList();
      if (rows.isEmpty) return;
      heading(label, 13);
      for (final row in rows) {
        para(row);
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

    heading(title, 26);
    para(overview);
    section('Topics covered', analysis.topicExplanations.map((t) => t.topic));
    for (var i = 0; i < analysis.topicExplanations.length; i++) {
      final t = analysis.topicExplanations[i];
      chapters.add(pw.NewPage());
      heading('${i + 1}. ${t.topic}', 20);
      para(t.simpleMeaning);
      section('How it works', [t.howSpeakerExplained, t.whyItMatters]);
      section('Workflow', [
        for (var j = 0; j < t.workflowSteps.length; j++)
          '${j + 1}. ${t.workflowSteps[j]}',
      ]);
      if (options.includeDiagrams && i < topicImages.length) {
        final v = topicImages[i];
        if (await v.file.exists()) {
          if (v.file.path.toLowerCase().endsWith('.svg')) {
            chapters.add(
              pw.SvgImage(
                svg: await v.file.readAsString(),
                height: 170,
                fit: pw.BoxFit.contain,
              ),
            );
          } else {
            chapters.add(
              pw.Image(
                pw.MemoryImage(await v.file.readAsBytes()),
                height: 170,
                fit: pw.BoxFit.contain,
              ),
            );
          }
          if (v.caption != t.howSpeakerExplained) {
            para(v.caption);
          }
        }
      }
      if (options.includeExamples) {
        section('Worked example', [t.realExample]);
        final b = t.beforeAfterTable;
        if (b != null) {
          if (b.beforeRows.isNotEmpty) {
            if (b.beforeTitle.toLowerCase() != "worked example") {
              para(b.beforeTitle);
            }
            table(b.beforeHeaders, b.beforeRows);
          }
          if (b.afterRows.isNotEmpty) {
            if (b.afterTitle.toLowerCase() != "worked example") {
              para(b.afterTitle);
            }
            table(b.afterHeaders, b.afterRows);
          }
        }
        para(t.expectedResult);
      }
      if (options.includeCode) {
        for (final c in t.codeExamples) {
          section(c.language, [c.purpose, c.code, ...c.lineExplanations]);
        }
      }
      section('Common mistakes', t.commonMistakes);
      if (t.keyTakeaway != t.expectedResult &&
          t.keyTakeaway != t.howSpeakerExplained) {
        section('Key takeaway', [t.keyTakeaway]);
      }
      if (options.includeSourceRefs) {
        section('Meeting evidence', [t.timestampRange, ...t.meetingFacts]);
      }
      if (options.includeExercises) {
        section('Review', t.educationalNotes);
      }
    }
    section('Decisions', analysis.decisionsMade);
    table(
      ['Action', 'Owner', 'Deadline'],
      [
        for (final a in analysis.actionItemEntries)
          [a.task, a.owner, a.deadline],
      ],
    );
    if (options.includeExercises) {
      section('Practice exercises', analysis.practiceExercises);
    }
    if (options.includeGlossary) {
      table(
        ['Term', 'Meaning'],
        [
          for (final g in analysis.glossary) [g.term, g.definition],
        ],
      );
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
