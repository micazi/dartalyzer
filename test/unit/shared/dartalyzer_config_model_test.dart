import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_config_unit_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('DartalyzerConfig', () {
    test('defaults have expected values and pass validation', () {
      const config = DartalyzerConfig.defaults;
      expect(config.includeGenerated, isFalse);
      expect(config.excludeDirectories, isEmpty);
      expect(config.generatedSuffixes, isEmpty);
      expect(config.debounceMilliseconds, equals(250));
      expect(config.generateDocumentation, isTrue);
      expect(() => config.validate(), returnsNormally);
    });

    test(
      'validate throws InvalidConfigurationException on non-positive debounce',
      () {
        const zeroConfig = DartalyzerConfig(debounceMilliseconds: 0);
        const negativeConfig = DartalyzerConfig(debounceMilliseconds: -10);

        expect(
          () => zeroConfig.validate(configPath: 'custom/config.json'),
          throwsA(
            isA<InvalidConfigurationException>()
                .having((e) => e.path, 'path', 'custom/config.json')
                .having(
                  (e) => e.message,
                  'message',
                  contains('Invalid debounceMilliseconds'),
                ),
          ),
        );
        expect(
          () => negativeConfig.validate(),
          throwsA(isA<InvalidConfigurationException>()),
        );
      },
    );

    test('toJson and fromJson round-trip and trim string lists', () {
      final parsed = DartalyzerConfig.fromJson({
        'includeGenerated': true,
        'excludeDirectories': ['  generated_dir  ', '', '  '],
        'generatedSuffixes': ['.custom.dart', '  '],
        'debounceMilliseconds': 400,
        'generateDocumentation': false,
        'schemaVersion': 99, // legacy key ignored tolerantly (DEC-005)
      });

      expect(parsed.includeGenerated, isTrue);
      expect(parsed.excludeDirectories, equals(['generated_dir']));
      expect(parsed.generatedSuffixes, equals(['.custom.dart']));
      expect(parsed.debounceMilliseconds, equals(400));
      expect(parsed.generateDocumentation, isFalse);

      final json = parsed.toJson();
      expect(json.containsKey('schemaVersion'), isFalse);
      expect(json['includeGenerated'], isTrue);
      expect(json['excludeDirectories'], equals(['generated_dir']));
      expect(json['generatedSuffixes'], equals(['.custom.dart']));
      expect(json['debounceMilliseconds'], equals(400));
      expect(json['generateDocumentation'], isFalse);
    });

    test('fromJson applies defaults when fields are missing or wrong type', () {
      final parsed = DartalyzerConfig.fromJson({
        'includeGenerated': 'not_a_bool',
        'excludeDirectories': 'not_a_list',
        'generatedSuffixes': 123,
        'debounceMilliseconds': '250',
        'generateDocumentation': null,
      });

      expect(parsed.includeGenerated, isFalse);
      expect(parsed.excludeDirectories, isEmpty);
      expect(parsed.generatedSuffixes, isEmpty);
      expect(parsed.debounceMilliseconds, equals(250));
      expect(parsed.generateDocumentation, isTrue);
    });

    test('saveToDirectory and loadOrCreate round-trip on disk', () {
      final missing = DartalyzerConfig.loadOrCreate(tempDir.path);
      expect(missing.debounceMilliseconds, equals(250));

      const custom = DartalyzerConfig(
        includeGenerated: true,
        excludeDirectories: ['fixtures'],
        generatedSuffixes: ['.custom.dart'],
        debounceMilliseconds: 150,
        generateDocumentation: false,
      );
      final saved = custom.saveToDirectory(tempDir.path);
      expect(saved.existsSync(), isTrue);
      expect(
        saved.path,
        equals(DartalyzerConfig.resolveConfigPath(tempDir.path)),
      );

      final loaded = DartalyzerConfig.loadOrCreate(tempDir.path);
      expect(loaded.includeGenerated, isTrue);
      expect(loaded.excludeDirectories, equals(['fixtures']));
      expect(loaded.generatedSuffixes, equals(['.custom.dart']));
      expect(loaded.debounceMilliseconds, equals(150));
      expect(loaded.generateDocumentation, isFalse);
    });

    test('loadOrCreate throws InvalidConfigurationException on bad JSON', () {
      final configFile = File(
        p.join(tempDir.path, DartalyzerConfig.relativeConfigPath),
      );
      configFile.parent.createSync(recursive: true);

      configFile.writeAsStringSync('{invalid json');
      expect(
        () => DartalyzerConfig.loadOrCreate(tempDir.path),
        throwsA(isA<InvalidConfigurationException>()),
      );

      configFile.writeAsStringSync('["not", "an", "object"]');
      expect(
        () => DartalyzerConfig.loadOrCreate(tempDir.path),
        throwsA(
          isA<InvalidConfigurationException>().having(
            (e) => e.message,
            'message',
            contains('Root JSON value must be an object'),
          ),
        ),
      );
    });

    test('toFilePolicy and toGeneratedClassifier propagate config rules', () {
      const config = DartalyzerConfig(
        excludeDirectories: ['custom_ignored'],
        generatedSuffixes: ['.custom.dart'],
      );

      final policy = config.toFilePolicy();
      expect(policy.shouldInclude('lib/main.dart'), isTrue);
      expect(policy.shouldInclude('custom_ignored/foo.dart'), isFalse);
      expect(policy.shouldTraverseDirectory('custom_ignored'), isFalse);

      final classifier = config.toGeneratedClassifier();
      expect(classifier.isGenerated('lib/user.g.dart'), isTrue);
      expect(classifier.isGenerated('lib/user.custom.dart'), isTrue);
      expect(classifier.isGenerated('lib/user.dart'), isFalse);
    });
  });
}
