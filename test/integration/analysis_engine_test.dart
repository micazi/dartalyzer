import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/analysis_engine.dart';
import 'package:dartalyzer/src/engines/project_engine/project_engine.dart';
import 'package:test/test.dart';

import '../test_helpers/test_fixtures_helper.dart';

void main() {
  late TestFixturesHelper fixtures;

  setUpAll(() {
    fixtures = TestFixturesHelper.create();
  });

  tearDownAll(() {
    fixtures.dispose();
  });

  String fixture(String name) => fixtures.fixture(name);
  group('SymbolId', () {
    test('formats and parses canonical symbol ID correctly', () {
      final id = SymbolId(
        packageName: 'dartalyzer',
        filePath: 'lib/dartalyzer.dart',
        qualifiedName: 'DartalyzerProject.open',
      );

      expect(
        id.canonicalValue,
        equals('package:dartalyzer/lib/dartalyzer.dart#DartalyzerProject.open'),
      );
      expect(id.toString(), equals(id.canonicalValue));

      final parsed = SymbolId.parse(id.canonicalValue);
      expect(parsed.packageName, equals('dartalyzer'));
      expect(parsed.filePath, equals('lib/dartalyzer.dart'));
      expect(parsed.qualifiedName, equals('DartalyzerProject.open'));
      expect(parsed, equals(id));
    });

    test('creates child symbol IDs', () {
      final parentId = SymbolId(
        packageName: 'my_pkg',
        filePath: 'lib/user.dart',
        qualifiedName: 'User',
      );

      final childId = parentId.child('name');
      expect(
        childId.canonicalValue,
        equals('package:my_pkg/lib/user.dart#User.name'),
      );
    });

    test('throws FormatException on invalid format', () {
      expect(() => SymbolId.parse('invalid_id'), throwsFormatException);
      expect(() => SymbolId.parse('package:no_hash'), throwsFormatException);
    });
  });

  group('Engine 2 — Analysis Engine (Basic Package Fixture)', () {
    test('extracts top-level function from basic dart package', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      final analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);

      expect(analysis.projectSnapshot.name, equals('basic_dart_package'));
      expect(analysis.topLevelFunctions, isNotEmpty);

      final helloFunc = analysis.topLevelFunctions.firstWhere(
        (f) => f.name == 'hello',
      );
      expect(helloFunc.kind, equals(SymbolKind.function_));
      expect(helloFunc.isPublic, isTrue);
      expect(helloFunc.location.filePath, equals('lib/basic.dart'));
      expect(helloFunc.location.startLine, greaterThan(0));
    });
  });

  group('Engine 2 — Analysis Engine (Dartalyzer Project Itself)', () {
    late DartalyzerProject project;
    late DartalyzerAnalysisSnapshot analysis;

    setUpAll(() async {
      project = await DartalyzerProject.open(Directory.current.path);
      analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);
    });

    test('discovers core classes in Dartalyzer', () {
      expect(analysis.classes, isNotEmpty);

      final classNames = analysis.classes.map((c) => c.name).toSet();
      expect(classNames, contains('DartalyzerProject'));
      expect(classNames, contains('DartalyzerAnalysisEngine'));
      expect(classNames, contains('DartalyzerSymbol'));
      expect(classNames, contains('SymbolId'));
    });

    test('discovers enums and their constants', () {
      expect(analysis.enums, isNotEmpty);

      final enumNames = analysis.enums.map((e) => e.name).toSet();
      expect(enumNames, contains('SymbolKind'));
      expect(enumNames, contains('RelationshipKind'));
      expect(enumNames, contains('DiagnosticSeverity'));

      final symbolKindConstants = analysis.symbols
          .where(
            (s) =>
                s.kind == SymbolKind.enumConstant_ &&
                s.parentId?.qualifiedName == 'SymbolKind',
          )
          .map((s) => s.name)
          .toSet();

      expect(symbolKindConstants, contains('class_'));
      expect(symbolKindConstants, contains('method_'));
      expect(symbolKindConstants, contains('function_'));
    });

    test('resolves class inheritance and implements relationships', () {
      expect(analysis.relationships, isNotEmpty);

      // SymbolId implements Comparable<SymbolId>
      final implementsRels = analysis.relationships
          .where((r) => r.kind == RelationshipKind.implements_)
          .toList();

      expect(implementsRels, isNotEmpty);
      final hasComparable = implementsRels.any(
        (r) =>
            r.fromId.qualifiedName == 'SymbolId' &&
            r.toId.qualifiedName.contains('Comparable'),
      );
      expect(hasComparable, isTrue);
    });

    test(
      'resolves structural containment relationships (class contains method)',
      () {
        final containsRels = analysis.relationships
            .where((r) => r.kind == RelationshipKind.contains_)
            .toList();

        expect(containsRels, isNotEmpty);
        final hasProjectSnapshotRoot = containsRels.any(
          (r) =>
              r.fromId.qualifiedName == 'DartalyzerProjectSnapshot' &&
              r.toId.qualifiedName == 'DartalyzerProjectSnapshot.rootPath',
        );
        expect(hasProjectSnapshotRoot, isTrue);
      },
    );

    test('resolves method overrides with @override', () {
      final overrideRels = analysis.relationships
          .where((r) => r.kind == RelationshipKind.overrides_)
          .toList();

      expect(overrideRels, isNotEmpty);
      final hasToString = overrideRels.any(
        (r) => r.fromId.qualifiedName.endsWith('.toString'),
      );
      expect(hasToString, isTrue);
    });

    test('resolves method and function invocations (calls)', () {
      final callRels = analysis.relationships
          .where((r) => r.kind == RelationshipKind.calls_)
          .toList();

      expect(callRels, isNotEmpty);
      for (final call in callRels) {
        expect(call.fromId, isNotNull);
        expect(call.toId, isNotNull);
        expect(call.kind, equals(RelationshipKind.calls_));
      }
    });

    test('records zero compile errors for Dartalyzer codebase', () {
      expect(analysis.hasErrors, isFalse);
      expect(analysis.errorCount, equals(0));
    });

    test('snapshot JSON serialization round-trip', () {
      final json = analysis.toJson();
      expect(json['project_name'], equals('dartalyzer'));
      expect(json['symbols'], isNotEmpty);
      expect(json['relationships'], isNotEmpty);
    });

    test('lightweight diagnose() returns report across project', () async {
      final report = await DartalyzerAnalysisEngine.diagnose(project.snapshot);

      expect(report.projectName, equals('dartalyzer'));
      expect(report.hasErrors, isFalse);
      expect(report.errorCount, equals(0));
      expect(report.toFormattedString(), contains('No compiler diagnostics'));
    });

    test(
      'diagnose(targetFiles: ...) filters specifically to targeted file',
      () async {
        final report = await DartalyzerAnalysisEngine.diagnose(
          project.snapshot,
          targetFiles: ['lib/dartalyzer.dart'],
        );

        expect(report.hasErrors, isFalse);
        for (final diag in report.diagnostics) {
          expect(diag.location.filePath, equals('lib/dartalyzer.dart'));
        }
      },
    );
  });
}
