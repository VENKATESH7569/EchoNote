import 'dart:io';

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
  section('Topics covered', analysis.topicExplanations.map((t) => t.topic));
  for (var i = 0; i < analysis.topicExplanations.length; i++) {
    final t = analysis.topicExplanations[i];

    heading('${i + 1}. ${t.topic}', 20);
    section("In Simple Words:", [t.simpleMeaning]);
    section("Subtopics", t.subtopics);
    section('How It Works:', [t.howSpeakerExplained, t.whyItMatters]);
    section('Step-by-Step Guide:', [
      for (var j = 0; j < t.workflowSteps.length; j++)
        '${j + 1}. ${t.workflowSteps[j]}',
    ]);
    if (options.includeDiagrams && i < topicImages.length) {
      final v = topicImages[i];
      if (await v.file.exists()) {
        blocks.add(GuideBlock("image", v.file.path));
        if (v.caption != t.howSpeakerExplained) {
          para(v.caption);
        }
      }
    }
    final reference = supplemental[i];
    if (reference != null) {
      blocks.add(GuideBlock("image", reference.file.path));
      para(reference.caption);
    }
    if (options.includeExamples) {
      section('Worked Example:', [t.realExample]);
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
        section(c.language, [c.purpose]);
        blocks.add(GuideBlock("code", c.code, language: c.language));
        section("Walkthrough", c.lineExplanations);
        section("Inputs", [c.inputsDescription]);
        section("Outputs", [c.outputsDescription]);
        section("Dependencies", [c.dependenciesNotes]);
        section("Troubleshooting", c.commonErrors);
      }
    }
    section("Applications", t.realWorldUseCases);
    section("Best practices", t.bestPractices);
    section("Technical corrections", t.technicalCorrections);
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
  section('Learning outcomes', {...analysis.learningOutcomes, ...analysis.importantPoints});
  section('Rules and constraints', analysis.businessRules);
  section('Questions discussed', [for (final q in analysis.qaItems) ...[q.question, q.answer]]);
  section('Recommended practices', analysis.bestPracticesSummary);
  section('Risks and blockers', analysis.risksAndBlockers);
  if (options.includeSourceRefs) section('Transcript corrections', analysis.sttRepairs);
  section('Decisions', analysis.decisionsMade);
  if (analysis.actionItemEntries.isEmpty) section('Action items', analysis.actionItems);
  table(
    ['Action', 'Owner', 'Deadline'],
    [
      for (final a in analysis.actionItemEntries) [a.task, a.owner, a.deadline],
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
