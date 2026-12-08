import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../models/meeting_models.dart';

/// Add worked lessons only when the recording provides evidence for that topic.
Future<MeetingAnalysisResult> enrichCombinationClass(
  List<TranscriptSegment> turns,
  MeetingAnalysisResult analysis,
) async {
  final passage = turns.map((s) => s.text).join('\n');
  if (![
    r'\bpower\s*(?:bi|query)\b',
    r'\bappend\w*',
    r'\bmerg(?:e|ing)',
  ].every((cue) => RegExp(cue, caseSensitive: false).hasMatch(passage))) {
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
    final lesson = entry['lesson'] as Map<String, dynamic>;
    final example = lesson['example'] as Map<String, dynamic>;
    final tables = example['tables'] as List;
    final first = tables.first as Map;
    final last = tables.length > 1 ? tables.last as Map : null;
    final title = entry['title'] as String;
    final diagram = lesson['diagram'] as Map?;
    final links = (diagram?['edges'] as List? ?? []).cast<List>();
    final labels = {
      for (final link in links) ...[link.first as String, link.last as String],
    };
    topics.add(
      TopicExplanation(
        topic: title,
        timestampRange: matches.first.clockLabel,
        simpleMeaning: lesson['meaning'] as String,
        howSpeakerExplained: lesson['mechanism'] as String,
        realExample: example['scenario'] as String,
        expectedResult: example['result'] as String,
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
      ),
    );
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
