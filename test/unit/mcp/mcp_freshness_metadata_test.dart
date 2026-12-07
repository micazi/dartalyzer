import 'package:dartalyzer/src/engines/shared/enums/completeness_enum.dart';
import 'package:dartalyzer/src/engines/shared/enums/freshness_enum.dart';
import 'package:dartalyzer/src/engines/shared/enums/processing_status_enum.dart';
import 'package:dartalyzer/src/engines/shared/models/index_status_model.dart';
import 'package:dartalyzer/src/engines/shared/models/snapshot_metadata_model.dart';
import 'package:dartalyzer/src/mcp/session/mcp_freshness_metadata.dart';
import 'package:test/test.dart';

void main() {
  group('McpIndexFreshness', () {
    test('fromIndexStatus omits warning when current', () {
      final ts = DateTime.utc(2026, 12, 6, 12, 0, 0);
      final status = IndexStatus(
        exists: true,
        status: ProcessingStatus.ready,
        freshness: Freshness.current,
        completeness: Completeness.complete,
        generationId: 'gen_1',
        lastCommittedAt: ts,
      );

      final freshness = McpIndexFreshness.fromIndexStatus(status);
      expect(freshness.isStale, isFalse);
      expect(freshness.warning, isNull);
      expect(
        freshness.toJson(),
        equals({
          'freshness': 'current',
          'completeness': 'complete',
          'is_stale': false,
          'generation_id': 'gen_1',
          'last_committed_at': ts.toIso8601String(),
        }),
      );
    });

    test('fromIndexStatus emits actionable warning when stale', () {
      final status = IndexStatus(
        exists: true,
        status: ProcessingStatus.ready,
        freshness: Freshness.stale,
        completeness: Completeness.partial,
        generationId: 'gen_2',
      );

      final freshness = McpIndexFreshness.fromIndexStatus(status);
      expect(freshness.isStale, isTrue);
      expect(freshness.warning, equals(McpIndexFreshness.staleWarning));
      final json = freshness.toJson();
      expect(json['is_stale'], isTrue);
      expect(json['freshness'], equals('stale'));
      expect(json['completeness'], equals('partial'));
      expect(json['warning'], contains('dartalyzer_reconcile'));
    });

    test('fromMetadata supports warningOverride', () {
      final meta = SnapshotMetadata.ready(
        generationId: 'gen_3',
        inputFingerprint: 'abc',
        freshness: Freshness.stale,
      );

      final freshness = McpIndexFreshness.fromMetadata(
        meta,
        warningOverride: 'Custom warning',
      );
      expect(freshness.isStale, isTrue);
      expect(freshness.warning, equals('Custom warning'));
    });
  });
}
