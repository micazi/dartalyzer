import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Materializes isolated test fixture projects inside a temporary directory
/// so tests never depend on checked-in fixture lockfiles or pollute the repo.
final class TestFixturesHelper {
  final Directory rootDir;

  TestFixturesHelper._(this.rootDir);

  /// Creates a new isolated fixture workspace in [Directory.systemTemp].
  factory TestFixturesHelper.create({String prefix = 'dartalyzer_fixtures_'}) {
    final dir = Directory.systemTemp.createTempSync(prefix);
    final helper = TestFixturesHelper._(dir);
    helper._materializeAll();
    return helper;
  }

  /// Resolves a path inside the temporary fixtures root (e.g. `basic_dart_package`).
  String fixture(String relativePath) {
    return p.normalize(p.join(rootDir.path, relativePath));
  }

  /// Alias for [fixture].
  String path(String relativePath) => fixture(relativePath);

  /// Deletes the temporary fixture directory recursively.
  void dispose() {
    if (rootDir.existsSync()) {
      try {
        rootDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  void _writeFile(String relPath, String content) {
    final file = File(p.join(rootDir.path, relPath));
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    file.writeAsStringSync(content);
  }

  void _materializeAll() {
    _writeBasicDartPackage();
    _writeFlutterApp();
    _writeNoLockfile();
    _writeDepOverrides();
    _writeInvalidPubspec();
    _writePathDep();
    _writeWorkspace();
  }

  void _writeBasicDartPackage() {
    _writeFile('basic_dart_package/pubspec.yaml', '''
name: basic_dart_package
description: A basic Dart package fixture for testing.
version: 1.0.0
publish_to: none

environment:
  sdk: "^3.13.4"

dependencies:
  path: ^1.9.0

dev_dependencies:
  test: ^1.25.0
''');

    _writeFile('basic_dart_package/pubspec.lock', '''
packages:
  _fe_analyzer_shared:
    dependency: transitive
    description:
      name: _fe_analyzer_shared
      url: "https://pub.dev"
    source: hosted
    version: "108.0.0"
  path:
    dependency: "direct main"
    description:
      name: path
      url: "https://pub.dev"
    source: hosted
    version: "1.9.1"
  test:
    dependency: "direct dev"
    description:
      name: test
      url: "https://pub.dev"
    source: hosted
    version: "1.32.0"
sdks:
  dart: ">=3.13.4 <4.0.0"
''');

    _writeFile(
      'basic_dart_package/.dart_tool/package_config.json',
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {
            'name': 'basic_dart_package',
            'rootUri': '../',
            'packageUri': 'lib/',
            'languageVersion': '3.13',
          },
        ],
      }),
    );

    _writeFile('basic_dart_package/lib/basic.dart', '''
// Basic library file for testing.
void hello() => print('Hello from basic_dart_package');
''');

    _writeFile('basic_dart_package/test/basic_test.dart', '''
// Test file for testing.
void main() {}
''');
  }

  void _writeFlutterApp() {
    _writeFile('flutter_app/pubspec.yaml', '''
name: flutter_app
description: A Flutter application fixture for testing.
version: 2.0.0+1
publish_to: none

environment:
  sdk: "^3.13.4"
  flutter: "^3.47.0"

dependencies:
  flutter:
    sdk: flutter
  auto_route: ^11.2.0

dev_dependencies:
  flutter_test:
    sdk: flutter
  build_runner: ^2.13.1
''');

    _writeFile('flutter_app/pubspec.lock', '''
packages:
  _fe_analyzer_shared:
    dependency: transitive
    description:
      name: _fe_analyzer_shared
      url: "https://pub.dev"
    source: hosted
    version: "108.0.0"
  auto_route:
    dependency: "direct main"
    description:
      name: auto_route
      url: "https://pub.dev"
    source: hosted
    version: "11.2.0"
  build_runner:
    dependency: "direct dev"
    description:
      name: build_runner
      url: "https://pub.dev"
    source: hosted
    version: "2.16.1"
  flutter:
    dependency: "direct main"
    description: flutter
    source: sdk
    version: "0.0.0"
  flutter_test:
    dependency: "direct dev"
    description: flutter
    source: sdk
    version: "0.0.0"
sdks:
  dart: ">=3.13.4 <4.0.0"
  flutter: ">=3.47.0"
''');

    _writeFile(
      'flutter_app/.dart_tool/package_config.json',
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {
            'name': 'flutter_app',
            'rootUri': '../',
            'packageUri': 'lib/',
            'languageVersion': '3.13',
          },
        ],
      }),
    );

    _writeFile('flutter_app/lib/main.dart', '''
// Main Flutter app
void main() {}
''');

    _writeFile('flutter_app/lib/main.g.dart', '''
// Generated file for testing classification.
// GENERATED CODE - DO NOT MODIFY BY HAND
''');

    _writeFile('flutter_app/lib/models/user.dart', '''
// User model
class User {}
''');

    _writeFile('flutter_app/lib/models/user.freezed.dart', '''
// Freezed generated file for testing.
''');
  }

  void _writeNoLockfile() {
    _writeFile('no_lockfile/pubspec.yaml', '''
name: no_lockfile_pkg
description: Package with no pubspec.lock for testing.
version: 1.0.0
publish_to: none

environment:
  sdk: "^3.13.4"

dependencies:
  path: ^1.9.0
''');

    _writeFile('no_lockfile/lib/main.dart', 'void main() {}\n');
  }

  void _writeDepOverrides() {
    _writeFile('dep_overrides/pubspec.yaml', '''
name: dep_overrides_pkg
description: Package with dependency overrides for testing.
version: 1.0.0
publish_to: none

environment:
  sdk: "^3.13.4"

dependencies:
  path: ^1.9.0

dependency_overrides:
  path:
    path: ../../fake_path_package
''');

    _writeFile('dep_overrides/lib/main.dart', 'void main() {}\n');
  }

  void _writeInvalidPubspec() {
    _writeFile('invalid_pubspec/pubspec.yaml', '''
this is not valid yaml: [
  totally broken
name
''');
  }

  void _writePathDep() {
    _writeFile('path_dep/app/pubspec.yaml', '''
name: app_with_path_dep
description: App with path dependency fixture.
version: 1.0.0
publish_to: none

environment:
  sdk: "^3.13.4"

dependencies:
  shared_package:
    path: ../shared_package
''');

    _writeFile('path_dep/app/lib/main.dart', 'void main() {}\n');

    _writeFile('path_dep/shared_package/pubspec.yaml', '''
name: shared_package
description: Shared package for path dependency testing.
version: 0.1.0
publish_to: none

environment:
  sdk: "^3.13.4"
''');

    _writeFile(
      'path_dep/shared_package/lib/shared.dart',
      'void sharedFunction() {}\n',
    );
  }

  void _writeWorkspace() {
    _writeFile('workspace/pubspec.yaml', '''
name: workspace_root
description: Workspace root fixture for testing.
publish_to: none

environment:
  sdk: "^3.13.4"

workspace:
  - packages/package_a
  - packages/package_b
''');

    _writeFile('workspace/packages/package_a/pubspec.yaml', '''
name: package_a
description: Workspace member A.
publish_to: none

environment:
  sdk: "^3.13.4"

resolution: workspace
''');

    _writeFile(
      'workspace/packages/package_a/lib/package_a.dart',
      'void packageA() {}\n',
    );

    _writeFile('workspace/packages/package_b/pubspec.yaml', '''
name: package_b
description: Workspace member B.
publish_to: none

environment:
  sdk: "^3.13.4"

resolution: workspace
''');

    _writeFile(
      'workspace/packages/package_b/lib/package_b.dart',
      'void packageB() {}\n',
    );
  }
}
