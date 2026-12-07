import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/analysis_engine.dart';
import 'package:dartalyzer/src/engines/project_engine/project_engine.dart';
import 'package:test/test.dart';

import '../../test_helpers/test_fixtures_helper.dart';

void main() {
  late TestFixturesHelper fixtures;

  setUpAll(() {
    fixtures = TestFixturesHelper.create();
  });

  tearDownAll(() {
    fixtures.dispose();
  });

  String fixture(String name) => fixtures.fixture(name);
  group('Architectural Foundations — SnapshotMetadata & State', () {
    test(
      'initializes with ready status, current freshness, and complete coverage',
      () {
        final metadata = SnapshotMetadata.ready(
          generationId: 'gen_123',
          inputFingerprint: 'fp_abc',
          freshness: Freshness.current,
          completeness: Completeness.complete,
        );

        expect(metadata.generationId, equals('gen_123'));
        expect(metadata.inputFingerprint, equals('fp_abc'));
        expect(metadata.status, equals(ProcessingStatus.ready));
        expect(metadata.freshness, equals(Freshness.current));
        expect(metadata.completeness, equals(Completeness.complete));
        expect(metadata.isCurrentAndComplete, isTrue);
        expect(metadata.isPartial, isFalse);
      },
    );

    test('transitions cleanly to stale and partial via copyWith', () {
      final initial = SnapshotMetadata.ready(
        generationId: 'gen_1',
        inputFingerprint: 'fp_1',
      );

      final updated = initial.copyWith(
        freshness: Freshness.stale,
        completeness: Completeness.partial,
        unanalyzedFiles: ['lib/broken.dart'],
      );

      expect(updated.freshness, equals(Freshness.stale));
      expect(updated.completeness, equals(Completeness.partial));
      expect(updated.isCurrentAndComplete, isFalse);
      expect(updated.isPartial, isTrue);
      expect(updated.unanalyzedFiles, contains('lib/broken.dart'));
    });

    test(
      'serializes to and deserializes from JSON preserving all state fields',
      () {
        final metadata = SnapshotMetadata(
          generationId: 'gen_456',
          inputFingerprint: 'fp_xyz',
          engineVersion: '0.2.0',
          status: ProcessingStatus.ready,
          freshness: Freshness.stale,
          completeness: Completeness.partial,
          timestamp: DateTime(2026, 10, 24, 12, 0, 0),
          unanalyzedFiles: ['lib/missing.dart'],
          operationalErrors: ['Syntax error at line 5'],
        );

        final json = metadata.toJson();
        final parsed = SnapshotMetadata.fromJson(json);

        expect(parsed.generationId, equals('gen_456'));
        expect(parsed.inputFingerprint, equals('fp_xyz'));
        expect(parsed.engineVersion, equals('0.2.0'));
        expect(parsed.status, equals(ProcessingStatus.ready));
        expect(parsed.freshness, equals(Freshness.stale));
        expect(parsed.completeness, equals(Completeness.partial));
        expect(parsed.unanalyzedFiles, equals(['lib/missing.dart']));
        expect(parsed.operationalErrors, equals(['Syntax error at line 5']));
      },
    );
  });

  group('Architectural Foundations — SymbolId URI Schemes', () {
    test('formats and parses dart: scheme symbols', () {
      final id = SymbolId(
        packageName: 'dart',
        filePath: 'core',
        qualifiedName: 'String',
      );

      expect(id.canonicalValue, equals('dart:core#String'));
      expect(id.toString(), equals('dart:core#String'));

      final parsed = SymbolId.parse('dart:core#String');
      expect(parsed.packageName, equals('dart'));
      expect(parsed.filePath, equals('core'));
      expect(parsed.qualifiedName, equals('String'));
      expect(parsed.canonicalValue, equals('dart:core#String'));
    });

    test('creates child symbols on dart: scheme', () {
      final id = SymbolId(
        packageName: 'dart',
        filePath: 'async',
        qualifiedName: 'Future',
      );

      final child = id.child('value');
      expect(child.canonicalValue, equals('dart:async#Future.value'));
    });

    test(
      'package: scheme symbols continue to format and parse identically',
      () {
        final id = SymbolId(
          packageName: 'my_pkg',
          filePath: 'lib/auth.dart',
          qualifiedName: 'AuthService.login',
        );

        expect(
          id.canonicalValue,
          equals('package:my_pkg/lib/auth.dart#AuthService.login'),
        );
        final parsed = SymbolId.parse(id.canonicalValue);
        expect(parsed.canonicalValue, equals(id.canonicalValue));
      },
    );
  });

  group('Architectural Foundations — Project Snapshot Metadata', () {
    test(
      'DartalyzerProject exposes metadata and lifecycle accessors',
      () async {
        final project = await DartalyzerProject.open(
          fixture('basic_dart_package'),
        );

        expect(project.snapshot.metadata.generationId, isNotEmpty);
        expect(project.snapshot.freshness, equals(Freshness.current));
        expect(project.snapshot.completeness, equals(Completeness.complete));
        expect(
          project.snapshot.generationId,
          equals(project.snapshot.metadata.generationId),
        );
      },
    );
  });

  group(
    'Architectural Foundations — Partial Analysis and Scoped Execution',
    () {
      test('full project analysis reports Completeness.complete', () async {
        final project = await DartalyzerProject.open(
          fixture('basic_dart_package'),
        );
        final analysis = await DartalyzerAnalysisEngine.analyze(
          project.snapshot,
        );

        expect(analysis.completeness, equals(Completeness.complete));
        expect(analysis.isCurrentAndComplete, isTrue);
        expect(analysis.isPartial, isFalse);
        expect(analysis.unanalyzedFiles, isEmpty);
        expect(analysis.metadata.generationId, isNotEmpty);
      });

      test(
        'scoped project analysis with targetFiles reports Completeness.partial',
        () async {
          final project = await DartalyzerProject.open(
            fixture('basic_dart_package'),
          );
          final analysis = await DartalyzerAnalysisEngine.analyze(
            project.snapshot,
            targetFiles: ['lib/basic.dart'],
          );

          expect(analysis.symbols, isNotEmpty);
          expect(analysis.completeness, equals(Completeness.partial));
          expect(analysis.isPartial, isTrue);
          expect(analysis.isCurrentAndComplete, isFalse);
        },
      );
    },
  );

  group('Architectural Foundations — DartalyzerCoordinator', () {
    test(
      'opens project, coordinates analysis, and tracks refresh status',
      () async {
        final coordinator = await DartalyzerCoordinator.open(
          fixture('basic_dart_package'),
        );
        addTearDown(() => coordinator.close());

        expect(coordinator.name, equals('basic_dart_package'));
        expect(
          coordinator.projectSnapshot.freshness,
          equals(Freshness.current),
        );
        expect(coordinator.analysisSnapshot, isNull);

        // Perform analysis via coordinator
        final analysis = await coordinator.analyze();
        expect(analysis.symbols, isNotEmpty);
        expect(coordinator.analysisSnapshot, isNotNull);
        expect(
          coordinator.metadata.completeness,
          equals(Completeness.complete),
        );

        // Refresh without changes skips stages
        final refreshResult = await coordinator.refresh(force: false);
        expect(refreshResult.isSuccess, isTrue);
        expect(refreshResult.skippedStages, contains('project_engine'));
        expect(refreshResult.skippedStages, contains('analysis_engine'));

        // Force refresh updates stages
        final forceRefresh = await coordinator.refresh(force: true);
        expect(forceRefresh.isSuccess, isTrue);
        expect(forceRefresh.updatedStages, contains('project_engine'));
        expect(forceRefresh.updatedStages, contains('analysis_engine'));
      },
    );

    test('coordinator builds and opens index successfully', () async {
      final coordinator = await DartalyzerCoordinator.open(
        fixture('basic_dart_package'),
      );
      addTearDown(() => coordinator.close());

      final index = await coordinator.buildIndex();
      addTearDown(() => index.close());

      expect(index.metadata.status, equals(ProcessingStatus.ready));
      final opened = await coordinator.openIndex();
      addTearDown(() => opened.close());
      expect(opened.metadata.status, equals(ProcessingStatus.ready));
    });
  });
}
