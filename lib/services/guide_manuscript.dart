import 'dart:io';
import 'dart:convert';

import '../models/meeting_models.dart';

class GuideBlock {
  const GuideBlock(
    this.kind,
    this.text, {
    this.rows = const [],
    this.language = '',
  });
  final String kind;
  final String text;
  final String language;
  final List<List<String>> rows;
}

Future<List<GuideBlock>> buildManuscript(
  String title,
  String overview,
  MeetingAnalysisResult analysis,
  DocGenOptions options,
  List<({File file, String caption})> topicImages, {
  Map<int, ({File file, String relPath, String caption})> supplemental = const {},
}) async {
  final blocks = <GuideBlock>[];
  void heading(String text, double size) {
    blocks.add(
      GuideBlock(
        size >= 26
            ? 'h1'
            : size >= 20
            ? 'h2'
            : 'h3',
        text,
      ),
    );
  }

  void para(String text) {
    if (text.trim().isNotEmpty) blocks.add(GuideBlock('paragraph', text));
  }

  void section(String name, Iterable<String> values) {
    final content = values.where((s) => s.trim().isNotEmpty).toList();
    if (content.isEmpty) return;
    heading(name, 13);
    content.forEach(para);
  }

  void table(List<String> columns, List<List<String>> rows) {
    if (columns.isEmpty || rows.isEmpty) return;
    if (rows.any((r) => r.length != columns.length)) {
      throw FormatException('Worked table has inconsistent column counts');
    }
    blocks.add(GuideBlock('table', '', rows: [columns, ...rows]));
  }

  heading(title, 26);
  para(overview);
  heading('Topics Covered & Visual Explanations', 20);
  final titles = analysis.topicExplanations.map((t) => t.topic.trim().toLowerCase()).toList();
  if (options.style == DocxStylePreset.completeLearning && options.validateContent) {
    if (titles.isEmpty || titles.toSet().length != titles.length ||
        analysis.topicsDiscussed.any((name) => !titles.contains(name.trim().toLowerCase()))) {
      throw const FormatException('Missing or duplicate lesson titles');
    }
    for (final t in analysis.topicExplanations) {
      if (t.simpleMeaning.trim().isEmpty || t.howSpeakerExplained.trim().isEmpty ||
          t.simpleMeaning.trim() == t.howSpeakerExplained.trim() ||
          (options.includeExamples && (t.realExample.trim().isEmpty || t.expectedResult.trim().isEmpty))) {
        throw FormatException('Incomplete lesson for ${t.topic}');
      }
    }
  }
  for (final item in analysis.topicExplanations.indexed) {
    para('${item.$1 + 1}. ${item.$2.topic}');
  }
  for (var i = 0; i < analysis.topicExplanations.length; i++) {
    final t = analysis.topicExplanations[i];

    heading('${i + 1}. ${t.topic}', 20);
    final prose = (t.teaching['paragraphs'] as List?)?.cast<String>() ??
        <String>{t.simpleMeaning, t.whyItMatters, t.howSpeakerExplained,
          if (t.subtopics.any((s) => s.split(' ').length >= 7))
            t.subtopics.where((s) => s.split(' ').length >= 7).join(' '),
        }.where((s) => s.trim().isNotEmpty && s != t.expectedResult).toList();
    if (options.validateContent && options.style == DocxStylePreset.completeLearning &&
        (prose.length < 2 || prose.length > 4 || prose.join(' ').split(RegExp(r'\s+')).length < 48)) {
      throw FormatException('This topic needs a fuller explanation: ${t.topic}');
    }
    for (final p in options.includeConcepts ? prose : prose.take(1)) {
      para(p);
    }
    if (options.includeExamples) section('Practical example', [t.realExample]);
    final showTable = options.includeExamples && options.includeTables &&
        (t.beforeAfterTable != null || t.workedTables.isNotEmpty);
    final duplicatesTable = showTable &&
        const {'before_after', 'table'}.contains(t.diagramSpec?.diagramType);
    if (!duplicatesTable && options.includeDiagrams && i < topicImages.length && (options.includeExamples || t.teaching['figure_contains_example'] != true)) {
      final v = topicImages[i];
      if (await v.file.exists()) {
        blocks.add(GuideBlock("image", v.file.path));
        if (v.caption != t.howSpeakerExplained && v.caption != t.expectedResult) para(v.caption);
      }
    }
    if (options.includeExamples) {
      final b = t.beforeAfterTable;
      if (showTable && t.workedTables.isNotEmpty) {
        final tables = t.workedTables;
        final stacked = tables.length > 2 &&
            tables.every((t) => jsonEncode(t['columns']) == jsonEncode(tables.last['columns'])) &&
            jsonEncode(tables.take(tables.length - 1).expand((t) => t['rows'] as List).toList()) ==
                jsonEncode(tables.last['rows']);
        for (final example in stacked ? [tables.last] : tables) {
          if (example['title'] != 'Worked example') para(example['title'] as String);
          table((example['columns'] as List).cast<String>(), [
            for (final row in example['rows'] as List) (row as List).cast<String>(),
          ]);
        }
      } else if (showTable && b != null) {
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
    final implementation = t.teaching['implementation'] as String? ??
        t.workflowSteps.where((v) => !RegExp(r'^(prepare input|apply core rule|validate state|produce output)',caseSensitive:false).hasMatch(v))
          .map((v) => v.endsWith('.') ? v : '$v.').join(' ');
    para(implementation);
    final reference = supplemental[i];
    if (reference != null && options.includeScreenshots) {
      blocks.add(GuideBlock('image', reference.file.path));
      para(reference.caption);
    }
    if (options.includeCode && (t.teaching['show_code'] != false || options.style == DocxStylePreset.technicalGuide)) {
      for (final c in t.codeExamples) {
        if (implementation.isEmpty) para(c.purpose);
        blocks.add(GuideBlock("code", c.code, language: c.language));
        para(c.lineExplanations.where((v) => !v.startsWith('The in clause returns '))
          .map((s) => s.replaceFirst(RegExp(r'^[A-Za-z]+\. '),'')).join(' '));
        if (!options.includeExamples) para(c.outputsDescription);
      }
    }
    if (options.includeMistakes) {
      for (final warning in {...t.commonMistakes, for (final c in t.codeExamples) ...c.commonErrors}) {
        para(warning);
      }
    }
    t.technicalCorrections.forEach(para);
    if (options.includeExercises) section('Practice', t.educationalNotes);
  }
  section('Rules and constraints', analysis.businessRules);
  section('Questions discussed', [for (final q in analysis.qaItems) ...[q.question, q.answer]]);
  section('Recommended practices', analysis.bestPracticesSummary);
  section('Risks and blockers', analysis.risksAndBlockers);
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
  section("Uncertain interpretations", analysis.uncertainInterpretations);
  return blocks;
}

String manuscriptMarkdown(List<GuideBlock> blocks) {
  final out = StringBuffer();
  for (final b in blocks) {
    switch (b.kind) {
      case 'h1':
      case 'h2':
      case 'h3':
        out.writeln('${'#' * int.parse(b.kind[1])} ${b.text}');
      case 'image':
        final imageName = File(b.text).uri.pathSegments.last;
        out.writeln(
          '![Topic illustration](diagrams/${Uri.encodeComponent(imageName)})',
        );
      case 'table':
        for (var i = 0; i < b.rows.length; i++) {
          final row = b.rows[i].map(
            (c) => c.replaceAll('|', r'\|').replaceAll('\n', '<br>'),
          );
          out.writeln('| ${row.join(' | ')} |');
          if (i == 0) out.writeln('| ${row.map((_) => '---').join(' | ')} |');
        }
      case 'code':
        final lang = b.language.toLowerCase();
        var fence = String.fromCharCode(96) * 3;
        while (b.text.contains(fence)) {
          fence += String.fromCharCode(96);
        }
        out.writeln(
          '$fence${lang.contains('power query') || lang == 'm' ? 'powerquery' : lang}',
        );
        out.writeln(b.text);
        out.writeln(fence);
      default:
        out.writeln(b.text);
    }
    out.writeln();
  }
  return out.toString();
}
