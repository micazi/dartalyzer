import 'dart:io';

import 'package:dartalyzer/src/engines/analysis_engine/helpers/dart_sdk_locator_helper.dart';
import 'package:dartalyzer/src/engines/shared/models/dartalyzer_exception_model.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

String _createFakeSdk(
  Directory parent,
  String name, {
  bool useAllowedExperiments = false,
}) {
  final sdkDir = Directory(p.join(parent.path, name))
    ..createSync(recursive: true);
  if (useAllowedExperiments) {
    File(p.join(sdkDir.path, 'lib', '_internal', 'allowed_experiments.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{}');
  } else {
    File(p.join(sdkDir.path, 'lib', 'libraries.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{}');
  }
  return sdkDir.resolveSymbolicLinksSync();
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dart_sdk_locator_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('DartSdkLocator', () {
    test(
      'isValidSdkDirectory recognizes libraries.json and allowed_experiments.json',
      () {
        final sdk1 = _createFakeSdk(tempDir, 'sdk_lib');
        final sdk2 = _createFakeSdk(
          tempDir,
          'sdk_exp',
          useAllowedExperiments: true,
        );
        final invalid = Directory(p.join(tempDir.path, 'not_sdk'))
          ..createSync();

        expect(DartSdkLocator.isValidSdkDirectory(sdk1), isTrue);
        expect(DartSdkLocator.isValidSdkDirectory(sdk2), isTrue);
        expect(DartSdkLocator.isValidSdkDirectory(invalid.path), isFalse);
        expect(DartSdkLocator.isValidSdkDirectory(''), isFalse);
      },
    );

    test('prefers DART_SDK over FLUTTER_ROOT and PATH', () {
      final dartSdk = _createFakeSdk(tempDir, 'env_dart_sdk');
      final flutterRoot = Directory(p.join(tempDir.path, 'flutter_root'))
        ..createSync();
      _createFakeSdk(
        Directory(p.join(flutterRoot.path, 'bin', 'cache')),
        'dart-sdk',
      );

      final resolved = DartSdkLocator.locate(
        environment: {'DART_SDK': dartSdk, 'FLUTTER_ROOT': flutterRoot.path},
        resolvedExecutable: p.join(tempDir.path, 'bundle', 'bin', 'dartalyzer'),
        includeSystemFallbacks: false,
      );

      expect(resolved, equals(dartSdk));
    });

    test('resolves FLUTTER_ROOT/bin/cache/dart-sdk when DART_SDK is unset', () {
      final flutterRoot = Directory(p.join(tempDir.path, 'flutter_root'))
        ..createSync();
      final embeddedSdk = _createFakeSdk(
        Directory(p.join(flutterRoot.path, 'bin', 'cache')),
        'dart-sdk',
      );

      final resolved = DartSdkLocator.locate(
        environment: {'FLUTTER_ROOT': flutterRoot.path},
        resolvedExecutable: p.join(tempDir.path, 'bundle', 'bin', 'dartalyzer'),
        includeSystemFallbacks: false,
      );

      expect(resolved, equals(embeddedSdk));
    });

    test('resolves project-local .fvm/flutter_sdk/bin/cache/dart-sdk', () {
      final projDir = Directory(p.join(tempDir.path, 'my_project'))
        ..createSync();
      final fvmSdk = _createFakeSdk(
        Directory(p.join(projDir.path, '.fvm', 'flutter_sdk', 'bin', 'cache')),
        'dart-sdk',
      );

      final resolved = DartSdkLocator.locate(
        projectRoot: projDir.path,
        environment: const {},
        resolvedExecutable: p.join(tempDir.path, 'bundle', 'bin', 'dartalyzer'),
        includeSystemFallbacks: false,
      );

      expect(resolved, equals(fvmSdk));
    });

    test('resolves executable ancestor SDK and PATH dart binary', () {
      final exeSdk = _createFakeSdk(tempDir, 'exe_sdk');
      final exeBin = p.join(exeSdk, 'bin', 'dart');

      final fromExe = DartSdkLocator.locate(
        environment: const {},
        resolvedExecutable: exeBin,
        includeSystemFallbacks: false,
      );
      expect(fromExe, equals(exeSdk));

      final pathSdk = _createFakeSdk(tempDir, 'path_sdk');
      final pathBinDir = Directory(p.join(pathSdk, 'bin'))..createSync();
      File(p.join(pathBinDir.path, 'dart')).writeAsStringSync('#!/bin/sh\n');

      final fromPath = DartSdkLocator.locate(
        environment: {'PATH': pathBinDir.path},
        resolvedExecutable: p.join(tempDir.path, 'bundle', 'bin', 'dartalyzer'),
        isWindows: false,
        includeSystemFallbacks: false,
      );
      expect(fromPath, equals(pathSdk));
    });

    test(
      'requireSdkPath throws actionable CoordinatorException when no SDK exists',
      () {
        expect(
          () => DartSdkLocator.requireSdkPath(
            projectRoot: tempDir.path,
            environment: const {'PATH': '/nonexistent'},
            resolvedExecutable: p.join(
              tempDir.path,
              'bundle',
              'bin',
              'dartalyzer',
            ),
            includeSystemFallbacks: false,
          ),
          throwsA(
            isA<CoordinatorException>().having(
              (e) => e.message,
              'message',
              contains('DART_SDK'),
            ),
          ),
        );
      },
    );
  });
}
