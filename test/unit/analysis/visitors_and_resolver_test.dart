import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/analysis_engine.dart';
import 'package:dartalyzer/src/engines/project_engine/project_engine.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_visitors_unit_');
    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: visitor_pkg
environment:
  sdk: "^3.13.4"
''');
    Directory(p.join(tempDir.path, 'lib')).createSync();
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'extracts modern Dart declarations, relationships, and diagnostics',
    () async {
      File(p.join(tempDir.path, 'lib', 'sample.dart')).writeAsStringSync('''
/// A base service.
abstract class BaseService {
  String fetch();
}

mixin LoggingMixin {
  void log(String msg) {}
}

enum Role {
  admin('ADMIN'),
  user('USER');

  final String code;
  const Role(this.code);
}

extension type UserId(String value) implements Comparable<UserId> {
  @override
  int compareTo(UserId other) => value.compareTo(other.value);
}

typedef Handler = void Function(String input);

extension StringHelpers on String {
  String shout() => toUpperCase();
}

/// Concrete implementation.
class ApiService extends BaseService with LoggingMixin {
  static const int maxRetries = 3;

  @override
  String fetch() {
    log('fetching');
    final helper = topHelper();
    return helper.shout();
  }
}

String topHelper() {
  final svc = ApiService();
  return svc.toString();
}
''');

      final project = await DartalyzerProject.open(tempDir.path);
      final analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);

      expect(
        analysis.classes.map((c) => c.name),
        containsAll(['BaseService', 'ApiService']),
      );
      expect(analysis.mixins.map((m) => m.name), contains('LoggingMixin'));
      expect(analysis.enums.map((e) => e.name), contains('Role'));
      expect(analysis.extensionTypes.map((et) => et.name), contains('UserId'));
      expect(
        analysis.extensions.map((ex) => ex.name),
        contains('StringHelpers'),
      );
      expect(analysis.typedefs.map((t) => t.name), contains('Handler'));
      expect(
        analysis.topLevelFunctions.map((f) => f.name),
        contains('topHelper'),
      );
      expect(
        analysis.methods.map((m) => m.name),
        containsAll(['fetch', 'log', 'shout', 'compareTo']),
      );
      expect(
        analysis.fields.map((f) => f.name),
        containsAll(['maxRetries', 'code', 'value']),
      );

      final apiService = analysis.classes.firstWhere(
        (c) => c.name == 'ApiService',
      );
      final relsFromApi = analysis.relationshipsFrom(apiService.id);
      expect(
        relsFromApi.any((r) => r.kind == RelationshipKind.extends_),
        isTrue,
      );
      expect(
        relsFromApi.any((r) => r.kind == RelationshipKind.mixesIn_),
        isTrue,
      );

      final fetchMethod = analysis.methods.firstWhere((m) => m.name == 'fetch');
      final fetchRels = analysis.relationshipsFrom(fetchMethod.id);
      expect(
        fetchRels.any((r) => r.kind == RelationshipKind.overrides_),
        isTrue,
      );
      expect(fetchRels.any((r) => r.kind == RelationshipKind.calls_), isTrue);

      final topHelperFn = analysis.topLevelFunctions.firstWhere(
        (f) => f.name == 'topHelper',
      );
      expect(
        analysis
            .relationshipsFrom(topHelperFn.id)
            .any((r) => r.kind == RelationshipKind.instantiates_),
        isTrue,
      );

      // Snapshot helpers & JSON
      expect(analysis.findSymbol(apiService.id), equals(apiService));
      expect(analysis.symbolsInFile('lib/sample.dart'), isNotEmpty);
      expect(
        analysis.toJson()['symbol_count'],
        equals(analysis.symbols.length),
      );
    },
  );

  test(
    'captures compiler errors as diagnostics without crashing analysis',
    () async {
      File(p.join(tempDir.path, 'lib', 'broken.dart')).writeAsStringSync('''
class Broken {
  int bad() {
    return "not_an_int";
  }
}
''');

      final project = await DartalyzerProject.open(tempDir.path);
      final analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);

      expect(analysis.hasErrors, isTrue);
      expect(analysis.errorCount, greaterThan(0));
      expect(analysis.classes.map((c) => c.name), contains('Broken'));

      final report = await DartalyzerAnalysisEngine.diagnose(project.snapshot);
      expect(report.hasErrors, isTrue);
      expect(report.toFormattedString(), contains('lib/broken.dart'));
      expect(report.toFormattedString(), contains('return_of_invalid_type'));
    },
  );
}
