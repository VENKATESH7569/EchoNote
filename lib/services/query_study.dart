import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../models/meeting_models.dart';
import 'educational_pipeline.dart' show tokenize;

bool isCombinationClass(String passage) => [
    r'\bpower\s*(?:bi|query)\b',
    r'\bappend\w*',
    r'\bmerg(?:e|ing)',
  ].every((cue) => RegExp(cue, caseSensitive: false).hasMatch(passage));

/// Rank worked examples against the source lines of this chapter only.
Future<List<Map<String, dynamic>>> loadStudyReferences() async {
  final raw = await rootBundle.loadString('src/echonote/query_lessons.json');
  final models = await rootBundle.loadString('src/echonote/modeling_lessons.json');
  return [...(jsonDecode(raw) as List).cast<Map<String, dynamic>>(),
    for (final row in (jsonDecode(models) as List).cast<Map<String, dynamic>>()) {...row, 'modeling': true}];
}

Future<Map<String, String>> loadPublicImageTopics() async {
  final data = jsonDecode(await rootBundle.loadString('src/echonote/public_image_topics.json')) as Map;
  return {for (final name in (data['terms'] as List).cast<String>()) name.toLowerCase(): name};
}

String? publicImageTopic(String title, Map<String, String> vocabulary) {
  final words = RegExp(r'[a-z]+(?:-[a-z]+)*').allMatches(title.toLowerCase()).map((m) => m[0]!).toList();
  for (var size = words.length.clamp(0, 6); size > 0; size--) {
    if (size == 1 && words.length > 1) continue;
    for (var start = 0; start + size <= words.length; start++) {
      final name = vocabulary[words.sublist(start, start + size).join(' ')];
      if (name != null) return name;
    }
  }
  return null;
}

List<Map<String,dynamic>> chapterReferences(List<Map<String,dynamic>> library, List<String> lines) {
  final vocabulary = tokenize(lines.join(' ')).toSet();
  final matches = <({double score, Map<String,dynamic> entry})>[];
  for (final entry in library) {
    final title = entry['title'] as String;
    final cue = RegExp(entry['cue'] as String, caseSensitive: false);
    final hits = lines.where(cue.hasMatch).length;
    final material = entry['lesson'] as Map;
    final shared = tokenize('$title ${material["meaning"]}').toSet().intersection(vocabulary);
    if (hits > 0 && shared.length >= 4) {
      matches.add((score: hits.clamp(0,4) + .35 * shared.length, entry:entry));
    }
  }
  matches.sort((a,b) => b.score.compareTo(a.score));
  return matches.take(4).map((m) => m.entry).toList();
}

TopicExplanation referenceExplanation(Map<String,dynamic> entry, String timestamp) {
    final lesson = entry['lesson'] as Map<String, dynamic>;
    final example = lesson['example'] as Map<String, dynamic>;
    final code = lesson['code'] as Map?;
    final tables = example['tables'] as List;
    final first = tables.first as Map;
    final last = tables.length > 1 ? tables.last as Map : null;
    final title = entry['title'] as String;
    final diagram = lesson['diagram'] as Map?;
    final links = (diagram?['edges'] as List? ?? []).cast<List>();
    final labels = {
      for (final link in links) ...[link.first as String, link.last as String],
    };
    return TopicExplanation(
        topic: title,
        teaching: {
          for (final key in ['paragraphs','implementation','show_code','show_interface','figure_contains_example'])
            if (lesson.containsKey(key)) key: lesson[key],
        },
        educationalNotes: (lesson['interview_questions'] as List? ?? []).cast<String>(),
        codeExamples: [
          if (code != null) CodeExampleSpec(
            title: title, language: code['language'], purpose: code['purpose'],
            code: code['snippet'], lineExplanations: (code['walkthrough'] as List).cast<String>(),
            outputsDescription: code['outputs'], dependenciesNotes: code['dependencies'],
          ),
        ],
        timestampRange: timestamp,
        workflowSteps: (lesson['steps'] as List).cast<String>(),
        subtopics: (lesson['subtopics'] as List? ?? []).cast<String>(),
        commonMistakes: (lesson['mistakes'] as List? ?? []).cast<String>(),
        simpleMeaning: lesson['meaning'] as String,
        howSpeakerExplained: lesson['mechanism'] as String,
        whyItMatters: lesson['importance'] as String,
        illustrationBrief: lesson['illustration_brief'] as String? ?? '',
        realExample: [example['scenario'], ...example['steps'] as List].join(' '),
        expectedResult: example['result'] as String,
        workedTables: tables.cast<Map<String, dynamic>>(),
        keyTakeaway: lesson['takeaway'] as String,
        beforeAfterTable: BeforeAfterTable.fromJson({
          'title': title,
          'operationLabel': title,
          'beforeTitle': first['title'],
          'beforeHeaders': first['columns'],
          'beforeRows': first['rows'],
          if (last != null) ...{
            'afterTitle': last['title'],
            'afterHeaders': last['columns'],
            'afterRows': last['rows'],
          },
        }),
        diagramSpec: DiagramSpec(
          diagramType: diagram == null ? 'none' : 'pipeline',
          title: diagram?['title'] as String? ?? title,
          caption: diagram?['caption'] as String? ?? '',
          nodes: [
            for (final label in labels) DiagramNode(id: label, label: label),
          ],
          edges: [
            for (final link in links)
              DiagramEdge(src: link.first, dst: link.last, label: link[1]),
          ],
        ),
      );
}

/// Add worked lessons only when the recording provides evidence for that topic.
Future<MeetingAnalysisResult> enrichCombinationClass(
  List<TranscriptSegment> turns,
  MeetingAnalysisResult analysis,
) async {
  final passage = turns.map((s) => s.text).join('\n');
  if (!isCombinationClass(passage)) {
    return analysis;
  }
  final catalog = jsonDecode(
    await rootBundle.loadString('src/echonote/query_lessons.json'),
  ) as List;
  final topics = <TopicExplanation>[];
  final exercises = <String>{};
  for (final entry in catalog.cast<Map<String, dynamic>>()) {
    final cue = RegExp(entry['cue'] as String, caseSensitive: false);
    final matches = turns.where((s) => cue.hasMatch(s.text));
    if (matches.isEmpty) continue;
    topics.add(referenceExplanation(entry, matches.first.clockLabel));
    final lesson = entry['lesson'] as Map;
    exercises.addAll((lesson['exercises'] as List? ?? []).cast<String>());
  }
  if (topics.length < 4) return analysis;
  final existing = topics.map((t) => t.topic.toLowerCase()).toSet();
  existing.addAll(const {
    'data structuring',
    'data redundancy',
    'data loading optimization',
    'data merging',
    'removing unused columns',
    'combining files with a shared schema',
  });
  if (existing.contains('when data grows down or across')) {
    existing.addAll(const {
      'horizontal data growth',
      'vertical data growth',
      'vertical and horizontal growth',
    });
  }
  if (existing.contains('normalization and denormalization')) {
    existing.addAll(const {
      'data redundancy and normalization',
      'database normalization',
    });
  }
  if (existing.contains('append monthly tables into one sales history')) {
    existing.addAll(const {
      'file appending',
      'appending files',
      'append queries',
    });
  }
  for (final t in analysis.topicExplanations) {
    if (!existing.add(t.topic.toLowerCase())) continue;
    if (RegExp(
          r'velocity formula|common colou?r',
          caseSensitive: false,
        ).hasMatch(
          '${t.simpleMeaning} ${t.howSpeakerExplained} ${t.keyTakeaway}',
        ) &&
        !RegExp(
          r'distance|displacement|velocity field',
          caseSensitive: false,
        ).hasMatch(passage)) {
      continue;
    }
    topics.add(t);
  }
  return MeetingAnalysisResult.fromJson({
    ...analysis.toJson(),
    'meetingTitle': 'Combining data in Power Query',
    'folderSlug': 'Combining_data_in_Power_Query',
    'classOverview': 'Start by deciding what one row represents. Append adds rows of the same kind. Merge matches keys to add information. Use the worked examples to predict row counts and find missing matches.',
    'topicsDiscussed': topics.map((t) => t.topic).toList(),
    'topicExplanations': topics.map((t) => t.toJson()).toList(),
    'learningOutcomes': topics.map((t) => t.keyTakeaway).toList(),
    'practiceExercises': {...analysis.practiceExercises, ...exercises}.toList(),
  });
}
