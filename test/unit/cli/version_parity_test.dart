import 'dart:io';

import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:dartalyzer/src/mcp/protocol/mcp_models.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('Version Parity', () {
    test(
      'VERSION, pubspec.yaml, DartalyzerCli.packageVersion, and McpServerInfo.version match',
      () {
        final rootVersion = File('VERSION').readAsStringSync().trim();
        final pubspecYaml =
            loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
        final pubspecVersion = pubspecYaml['version'] as String;
        final mcpVersion = const McpServerInfo().version;

        expect(
          rootVersion,
          matches(RegExp(r'^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$')),
        );
        expect(pubspecVersion, equals(rootVersion));
        expect(DartalyzerCli.packageVersion, equals(rootVersion));
        expect(mcpVersion, equals(rootVersion));
      },
    );
  });
}
