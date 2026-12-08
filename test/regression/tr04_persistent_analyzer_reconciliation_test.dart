import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/helpers/declaration_diff_helper.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('TR04 — Analysis Engine and Persistent Reconciliation Optimizations', () {
    late Directory tempDir;
    late String rootPath;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync(
        'dartalyzer_persistent_reconciliation_test_',
      );
      rootPath = tempDir.path;

      // Create a valid Dart project fixture
      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: sample_opt_pkg
description: A sample package for optimization testing.
version: 1.0.0
environment:
  sdk: ">=3.0.0 <4.0.0"
''');

      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();
      File(p.join(libDir.path, 'models.dart')).writeAsStringSync('''
abstract interface class GreeterInterface {
  String greet(String name);
}

extension type SafeId(int id) implements Object {
  bool get isValid => id > 0;
}

class Service implements GreeterInterface {
  final SafeId serviceId;
  Service(this.serviceId);

  @override
  String greet(String name) => 'Hello \$name from \${serviceId.id}';

  void _internalHelper() {
    print('internal');
  }
}
''');
    });

    tearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test(
      '1. Syntactic fast-path diffContent extracts symbols and detects changes',
      () {
        final initialContent = File(
          p.join(rootPath, 'lib', 'models.dart'),
        ).readAsStringSync();
        final oldSymbols = DeclarationDiffHelper.extractSyntacticSymbols(
          content: initialContent,
          filePath: 'lib/models.dart',
          projectName: 'sample_opt_pkg',
        );

        expect(
          oldSymbols.map((s) => s.name),
          containsAll(['GreeterInterface', 'SafeId', 'Service']),
        );
        expect(
          oldSymbols.any((s) => s.kind == SymbolKind.extensionType_),
          isTrue,
        );

        // Diff against internal change only
        const internalChangeContent = '''
abstract interface class GreeterInterface {
  String greet(String name);
}

extension type SafeId(int id) implements Object {
  bool get isValid => id > 0;
}

class Service implements GreeterInterface {
  final SafeId serviceId;
  Service(this.serviceId);

  @override
  String greet(String name) => 'Hello \$name from \${serviceId.id}';

  void _internalHelper() {
    print('modified internal helper');
  }
}
''';

        final internalDiff = DeclarationDiffHelper.diffContent(
          oldSymbols: oldSymbols,
          newContent: internalChangeContent,
          filePath: 'lib/models.dart',
          projectName: 'sample_opt_pkg',
        );
        expect(internalDiff.requiresDependentReanalysis, isFalse);
        expect(
          internalDiff.changeKind,
          equals(SemanticChangeKind.internalOnly),
        );

        // Diff against public API change
        const publicChangeContent = '''
abstract interface class GreeterInterface {
  String greet(String name, {bool loud});
}

extension type SafeId(int id) implements Object {
  bool get isValid => id > 0;
}

class Service implements GreeterInterface {
  final SafeId serviceId;
  Service(this.serviceId);

  @override
  String greet(String name, {bool loud = false}) => 'Hello';
}
''';

        final publicDiff = DeclarationDiffHelper.diffContent(
          oldSymbols: oldSymbols,
          newContent: publicChangeContent,
          filePath: 'lib/models.dart',
          projectName: 'sample_opt_pkg',
        );
        expect(publicDiff.requiresDependentReanalysis, isTrue);
        expect(
          publicDiff.changeKind,
          equals(SemanticChangeKind.publicApiChanged),
        );
      },
    );

    test(
      '2. Persistent coordinator analysis collection re-analyzes edits without cache staleness',
      () async {
        final coordinator = await DartalyzerCoordinator.open(rootPath);
        addTearDown(() => coordinator.close());

        // 1. Initial build of index
        final initialResult = await coordinator.index();
        expect(initialResult.isSuccess, isTrue);

        // Verify extension type and its representation parameter were indexed
        final index = await coordinator.openIndex();
        try {
          final extTypeSymbols = await index.findSymbols(
            const SymbolQuery(kind: SymbolKind.extensionType_),
          );
          expect(extTypeSymbols.map((s) => s.name), contains('SafeId'));

          final idFieldSymbols = await index.findByName('id');
          expect(
            idFieldSymbols.any(
              (s) => s.parentId?.canonicalValue.contains('SafeId') == true,
            ),
            isTrue,
          );
        } finally {
          await index.close();
        }

        // 2. Modify file and reconcile
        final file = File(p.join(rootPath, 'lib', 'models.dart'));
        file.writeAsStringSync('''
abstract interface class GreeterInterface {
  String greet(String name);
}

extension type SafeId(int id) implements Object {
  bool get isValid => id > 0;
}

class Service implements GreeterInterface {
  final SafeId serviceId;
  Service(this.serviceId);

  @override
  String greet(String name) => 'Updated greeting for \$name';

  String farewell(String name) => 'Goodbye, \$name!';
}
''');

        final editResult = await coordinator.index();
        expect(editResult.isSuccess, isTrue);
        expect(editResult.updatedFiles, contains('lib/models.dart'));

        // Verify updated method exists in SQLite index
        final updatedIndex = await coordinator.openIndex();
        try {
          final farewellSymbols = await updatedIndex.findByName('farewell');
          expect(farewellSymbols, isNotEmpty);
          expect(farewellSymbols.first.name, equals('farewell'));
        } finally {
          await updatedIndex.close();
        }

        // 3. Second rapid modification to ensure persistent collection handles sequential edits cleanly
        file.writeAsStringSync('''
abstract interface class GreeterInterface {
  String greet(String name);
}

extension type SafeId(int id) implements Object {
  bool get isValid => id > 0;
}

class Service implements GreeterInterface {
  final SafeId serviceId;
  Service(this.serviceId);

  @override
  String greet(String name) => 'Third revision for \$name';

  String farewell(String name) => 'Farewell, \$name!';
  String cheer() => 'Hurray!';
}
''');

        final secondEditResult = await coordinator.index();
        expect(secondEditResult.isSuccess, isTrue);
        expect(secondEditResult.updatedFiles, contains('lib/models.dart'));

        final thirdIndex = await coordinator.openIndex();
        try {
          final cheerSymbols = await thirdIndex.findByName('cheer');
          expect(cheerSymbols, isNotEmpty);
        } finally {
          await thirdIndex.close();
        }
      },
    );
  });
}
