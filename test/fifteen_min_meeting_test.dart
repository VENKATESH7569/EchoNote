import 'dart:io';

import 'package:echonote/models/meeting_models.dart';
import 'package:echonote/services/llm_service.dart';
import 'package:echonote/services/meeting_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

List<TranscriptSegment> buildRealistic15MinMeeting(DateTime start) {
  final rawDialogue = <(int sec, String src, String text)>[
    (12, 'system', 'Um, good morning everyone, thanks for joining today’s fifteen minute engineering sync on our Q4 platform upgrade.'),
    (28, 'mic', 'Yeah, thanks! Let’s kick off with the API latency spikes we saw in production yesterday.'),
    (46, 'system', 'So basically, checkout API p95 latency jumped from 180 milliseconds to 1.4 seconds during peak traffic.'),
    (68, 'system', 'We traced it down to Postgres connection pool exhaustion when the analytics worker runs batch queries.'),
    (92, 'mic', 'Important takeaway: our primary read replica is sharing connections with heavy reporting jobs.'),
    (118, 'system', 'Exactly. If we isolate analytics queries onto a dedicated replica, checkout latency drops right back under 200 milliseconds.'),
    (145, 'mic', 'We agreed to deploy PgBouncer transaction pooling and route all reporting jobs to Replica B.'),
    (175, 'system', 'I will update the Terraform database module and test PgBouncer under load by Wednesday.'),
    (205, 'mic', 'Also, uh, make sure to add connection-pool saturation alerts in Grafana before the weekend.'),
    (235, 'system', 'Got it, I’ll configure the Grafana alert threshold at eighty percent pool usage.'),
    (270, 'system', 'Moving to the second topic: Android mobile background sync and battery drain complaints.'),
    (300, 'mic', 'Right, several Android users reported battery drain when background audio and sync ran continuously.'),
    (335, 'system', 'We profiled the foreground service and found the wake lock stayed active even during two hours of silence.'),
    (370, 'mic', 'That’s a critical risk for field users on twelve-hour shifts.'),
    (402, 'system', 'If we switch the speech detector to batched 512-sample frames and auto-pause after 90 seconds of silence, battery usage drops by 42 percent.'),
    (440, 'mic', 'We decided to enable adaptive silence detection by default in the v2.1 Android release.'),
    (472, 'system', 'I need to refactor the Kotlin wake-lock timeout and verify it on Pixel and Samsung devices by Thursday.'),
    (515, 'system', 'Next item: the external security audit findings for our OAuth token refresh flow.'),
    (550, 'mic', 'Yeah, the auditors flagged that refresh tokens were cached in plain SharedPreferences on older devices.'),
    (585, 'system', 'That is a high-severity security blocker before enterprise onboarding next Monday.'),
    (620, 'mic', 'Agreed, we must migrate all tokens to Android Keystore EncryptedSharedPreferences and Windows DPAPI.'),
    (655, 'system', 'Sarah confirmed that enterprise customer Acme Corp wants a staging demo on Friday afternoon.'),
    (690, 'mic', 'I will prepare the Acme Corp staging environment and run the security regression suite by Thursday evening.'),
    (725, 'system', 'Don’t forget to rotate the staging webhook secrets after the penetration test.'),
    (760, 'mic', 'Quick check on cloud inference costs before we wrap up the last three minutes.'),
    (790, 'system', 'Moving transcription and summarization to local on-device models cut our monthly GPU API spend by 6,400 dollars.'),
    (825, 'mic', 'Huge win. We finalized keeping the 2027 AI tooling budget flat and reallocating savings to QA automation.'),
    (855, 'system', 'Action item: I will send the updated Q4 budget breakdown and QA hiring requisition to finance by Friday.'),
    (885, 'mic', 'Awesome. Let’s reconvene Monday at 10 AM to confirm the Acme Corp launch readiness. Thanks everyone!'),
  ];

  return rawDialogue
      .map(
        (e) => TranscriptSegment(
          timestamp: start.add(Duration(seconds: e.$1)),
          source: e.$2,
          text: e.$3,
        ),
      )
      .toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('15-minute meeting end-to-end 3-file audit (Offline ML)', () async {
    final start = DateTime(2026, 12, 2, 10, 0, 0);
    final end = start.add(const Duration(minutes: 15));
    final segments = buildRealistic15MinMeeting(start);

    final storage = MeetingStorageService();
    final tempRoot = await Directory.systemTemp.createTemp('echonote_15m_');

    try {
      final offlineLlm = LlmService();
      final mlAnalysis = await offlineLlm.analyzeMeeting(
        segments,
        EchoNoteSettings(llmBackend: LlmBackendMode.offlineMlOnly),
      );
      final mlRec = await storage.saveFinalMeeting(
        draftFolder: null,
        startedAt: start,
        endedAt: end,
        segments: segments,
        analysis: mlAnalysis,
        customRoot: tempRoot.path,
      );

      final fullMd = await File(mlRec.fullNotesPath).readAsString();
      final summaryMd = await File(mlRec.summaryPath).readAsString();
      final highlightsMd = await File(mlRec.highlightsPath).readAsString();

      expect(mlRec.durationSeconds, 900);
      expect(fullMd, contains('Q4 platform upgrade'));
      expect(fullMd, contains('Acme Corp launch readiness'));
      expect(summaryMd, contains('Executive Summary'));
      expect(mlAnalysis.executiveSummary.length, greaterThanOrEqualTo(450));
      expect(mlAnalysis.executiveSummary, contains('\n\n'));
      expect(mlAnalysis.executiveSummary.toLowerCase(), anyOf(contains('postgres'), contains('pgbouncer'), contains('latency')));
      expect(mlAnalysis.executiveSummary.toLowerCase(), anyOf(contains('android'), contains('battery'), contains('wake')));
      expect(mlAnalysis.executiveSummary.toLowerCase(), anyOf(contains('oauth'), contains('security'), contains('acme'), contains('budget'), contains('6,400')));
      expect(highlightsMd, contains('- [ ]'));
      expect(mlAnalysis.importantPoints.length, greaterThanOrEqualTo(5));
      for (final h in mlAnalysis.importantPoints) {
        expect(h.toLowerCase(), isNot(contains('good morning')));
        expect(h.toLowerCase(), isNot(contains('thanks for joining')));
      }
      expect(mlAnalysis.actionItems.length, greaterThanOrEqualTo(5));
      expect(mlAnalysis.decisionsMade.length, greaterThanOrEqualTo(4));
      expect(mlAnalysis.risksAndBlockers.length, greaterThanOrEqualTo(3));
    } finally {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    }
  });
}
