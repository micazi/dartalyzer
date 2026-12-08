import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('DartalyzerException sealed hierarchy', () {
    test('all 12 subtypes preserve path, message, cause, and toString', () {
      final cause = StateError('root cause');
      final exceptions = <DartalyzerException>[
        ProjectNotFound(path: '/a', cause: cause),
        InvalidPubspec(path: '/b', cause: cause),
        UnsupportedProject(path: '/c', cause: cause),
        PackageConfigurationInvalid(path: '/d', cause: cause),
        FilesystemAccessFailure(path: '/e', cause: cause),
        WorkspaceResolutionFailure(path: '/f', cause: cause),
        IndexNotFoundException(path: '/g', cause: cause),
        IndexLockedException(path: '/h', cause: cause),
        IndexCorruptException(path: '/i', cause: cause),
        CoordinatorException(path: '/j', message: 'coord err', cause: cause),
        InvalidConfigurationException(
          path: '/k',
          message: 'cfg err',
          cause: cause,
        ),
        IndexQueryException(path: '/l', message: 'query err', cause: cause),
      ];

      for (final ex in exceptions) {
        final label = switch (ex) {
          ProjectNotFound() => 'ProjectNotFound',
          InvalidPubspec() => 'InvalidPubspec',
          UnsupportedProject() => 'UnsupportedProject',
          PackageConfigurationInvalid() => 'PackageConfigurationInvalid',
          FilesystemAccessFailure() => 'FilesystemAccessFailure',
          WorkspaceResolutionFailure() => 'WorkspaceResolutionFailure',
          IndexNotFoundException() => 'IndexNotFoundException',
          IndexLockedException() => 'IndexLockedException',
          IndexCorruptException() => 'IndexCorruptException',
          CoordinatorException() => 'CoordinatorException',
          InvalidConfigurationException() => 'InvalidConfigurationException',
          IndexQueryException() => 'IndexQueryException',
        };
        expect(label, isNotEmpty);
        expect(ex.path, startsWith('/'));
        expect(ex.message, isNotEmpty);
        expect(ex.cause, same(cause));
        expect(ex.toString(), contains('path: ${ex.path}'));
        expect(ex.toString(), contains('cause: Bad state: root cause'));
      }
    });
  });

  group('SnapshotMetadata, IndexStatus & DartalyzerStatus', () {
    test('SnapshotMetadata copyWith, JSON round-trip, and flags work', () {
      final now = DateTime.utc(2026, 12, 6, 10, 0);
      final meta = SnapshotMetadata.ready(
        generationId: 'gen_1',
        inputFingerprint: 'fp_1',
        timestamp: now,
        unanalyzedFiles: ['lib/broken.dart'],
        operationalErrors: ['warn'],
        completeness: Completeness.partial,
      );

      expect(meta.isPartial, isTrue);
      expect(meta.isCurrentAndComplete, isFalse);

      final updated = meta.copyWith(
        freshness: Freshness.stale,
        completeness: Completeness.complete,
      );
      expect(updated.freshness, equals(Freshness.stale));
      expect(updated.isCurrentAndComplete, isFalse);

      final restored = SnapshotMetadata.fromJson(meta.toJson());
      expect(restored.generationId, equals('gen_1'));
      expect(restored.unanalyzedFiles, equals(['lib/broken.dart']));
      expect(restored.operationalErrors, equals(['warn']));
      expect(restored.toString(), contains('gen_1'));
    });

    test('IndexStatus.missing and healthy checks work', () {
      final missing = IndexStatus.missing();
      expect(missing.exists, isFalse);
      expect(missing.isHealthy, isFalse);
      expect(missing.toJson()['status'], equals('missing'));

      final healthy = IndexStatus(
        exists: true,
        status: ProcessingStatus.ready,
        freshness: Freshness.current,
        completeness: Completeness.complete,
        generationId: 'gen_42',
        lastCommittedAt: DateTime.utc(2026, 12, 6),
        fileCount: 10,
        symbolCount: 50,
        relationshipCount: 80,
        diagnosticCount: 1,
      );
      expect(healthy.isHealthy, isTrue);
      expect(healthy.toJson()['symbol_count'], equals(50));
      expect(healthy.toString(), contains('symbols: 50'));
    });

    test('DartalyzerStatus.inspect detects config and docs on disk', () {
      final tempDir = Directory.systemTemp.createTempSync('status_unit_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final initial = DartalyzerStatus.inspect(
        projectRoot: tempDir.path,
        projectName: 'demo',
        config: DartalyzerConfig.defaults,
        indexStatus: IndexStatus.missing(),
      );
      expect(initial.isInitialized, isFalse);
      expect(initial.hasDocumentation, isFalse);
      expect(initial.hasIndex, isFalse);
      expect(initial.isReady, isFalse);
      expect(initial.toString(), contains('Uninitialized'));

      DartalyzerConfig.defaults.saveToDirectory(tempDir.path);
      Directory(
        p.join(tempDir.path, '.dartalyzer', 'docs'),
      ).createSync(recursive: true);

      final ready = DartalyzerStatus.inspect(
        projectRoot: tempDir.path,
        projectName: 'demo',
        config: DartalyzerConfig.defaults,
        indexStatus: const IndexStatus(
          exists: true,
          status: ProcessingStatus.ready,
          freshness: Freshness.current,
          completeness: Completeness.complete,
          generationId: 'g1',
        ),
      );
      expect(ready.isInitialized, isTrue);
      expect(ready.hasDocumentation, isTrue);
      expect(ready.isReady, isTrue);
      expect(ready.toJson()['is_initialized'], isTrue);
      expect(ready.toString(), contains('Initialized'));
    });
  });
}
