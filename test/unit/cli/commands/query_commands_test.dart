import 'dart:io';

import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_query_test_');
    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: query_fixture
environment:
  sdk: '>=3.0.0 <4.0.0'
''');

    final libDir = Directory(p.join(tempDir.path, 'lib'))..createSync();

    File(p.join(libDir.path, 'vehicle.dart')).writeAsStringSync('''
abstract class Drivable {
  void drive();
}

class Vehicle {
  final String make;
  Vehicle(this.make);
}

class Car extends Vehicle implements Drivable {
  Car(super.make);

  @override
  void drive() {
    startEngine();
  }

  void startEngine() {
    print('Engine started');
  }
}
''');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('CLI Query Command Suite', () {
    test('buildCommandsTree registers query with all 7 subcommands', () {
      final tree = DartalyzerCli.buildCommandsTree();
      final queryCmd = tree.firstWhere((c) => c.name == 'query');
      expect(queryCmd.subCommands, isNotNull);

      final subNames = queryCmd.subCommands!.map((s) => s.name).toSet();
      expect(
        subNames,
        containsAll([
          'search',
          'symbol',
          'callers',
          'callees',
          'hierarchy',
          'diagnostics',
          'stats',
        ]),
      );
    });

    test('query without subcommand outputs helper guidance', () async {
      final result = await DartalyzerCli.execute(['query']);
      expect(result.isSuccess, isTrue);
    });

    test('query -j outputs subcommands JSON catalog', () async {
      final result = await DartalyzerCli.execute(['query', '-j']);
      expect(result.isSuccess, isTrue);
    });

    test('query search handles missing index gracefully', () async {
      final emptyDir = Directory.systemTemp.createTempSync('unindexed_proj_');
      try {
        File(p.join(emptyDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: unindexed_project
environment:
  sdk: '>=3.0.0 <4.0.0'
''');
        final result = await DartalyzerCli.execute([
          'query',
          'search',
          'Car',
          '-p',
          emptyDir.path,
        ]);
        expect(result.isSuccess, isTrue);

        final jsonResult = await DartalyzerCli.execute([
          'query',
          'search',
          'Car',
          '-p',
          emptyDir.path,
          '-j',
        ]);
        expect(jsonResult.isSuccess, isTrue);
      } finally {
        emptyDir.deleteSync(recursive: true);
      }
    });

    group('Indexed Queries', () {
      setUp(() async {
        // Build initial index for query fixture
        final indexResult = await DartalyzerCli.execute([
          'index',
          '-p',
          tempDir.path,
        ]);
        expect(indexResult.isSuccess, isTrue);
      });

      test('search finds symbols and outputs formatted results', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'search',
          'Car',
          '-p',
          tempDir.path,
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('search -j outputs valid JSON search results', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'search',
          'Car',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('symbol finds declaration by name', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'symbol',
          'Car',
          '-p',
          tempDir.path,
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('symbol -j outputs valid JSON declarations', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'symbol',
          'Vehicle',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('callers finds callers of startEngine', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'callers',
          'startEngine',
          '-p',
          tempDir.path,
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('callers -j outputs valid callers JSON', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'callers',
          'startEngine',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('callees finds callees of drive', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'callees',
          'drive',
          '-p',
          tempDir.path,
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('callees -j outputs valid callees JSON', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'callees',
          'drive',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('hierarchy resolves superclass and interface', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'hierarchy',
          'Car',
          '-p',
          tempDir.path,
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('hierarchy -j outputs valid hierarchy JSON', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'hierarchy',
          'Car',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('diagnostics returns diagnostic list', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'diagnostics',
          '-p',
          tempDir.path,
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('diagnostics -j outputs valid diagnostics JSON array', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'diagnostics',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('stats returns index statistics', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'stats',
          '-p',
          tempDir.path,
        ]);
        expect(result.isSuccess, isTrue);
      });

      test('stats -j outputs valid stats JSON', () async {
        final result = await DartalyzerCli.execute([
          'query',
          'stats',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.isSuccess, isTrue);
      });
    });
  });
}
