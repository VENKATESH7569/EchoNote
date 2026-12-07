import '../models/meeting_models.dart';
import 'educational_pipeline.dart' as pipeline;

/// Offline ML/NLP analyzer backed by the domain-agnostic 5-stage educational pipeline.
class NlpSummarizerService {
  MeetingAnalysisResult analyze(
    List<TranscriptSegment> segments, {
    bool videoMode = false,
    String titleHint = '',
    DocGenOptions? docOptions,
    void Function(String)? onStageProgress,
  }) {
    return pipeline.runOffline5StagePipeline(
      segments,
      videoMode: videoMode,
      titleHint: titleHint,
      docOptions: docOptions,
      onStageProgress: onStageProgress,
    );
  }

  static String sanitizeSlug(String title) => pipeline.sanitizeSlug(title);
}
