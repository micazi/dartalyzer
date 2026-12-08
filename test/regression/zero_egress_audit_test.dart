import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/mcp/session/mcp_project_session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final class _ForbidNetworkHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    throw StateError('Outbound HTTP client creation is forbidden by BR-001.');
  }
}

String _stripLineComments(String source) {
  return source
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('//'))
      .join('\n');
}

void main() {
  group('Phase 9.1 — Zero-Egress Audit (BR-001)', () {
    test('lib/ and bin/ contain zero forbidden network APIs or imports', () {
      final repoRoot = Directory.current.path;
      final sourceDirs = [
        Directory(p.join(repoRoot, 'lib')),
        Directory(p.join(repoRoot, 'bin')),
      ];

      final forbiddenPatterns = <String, RegExp>{
        'HttpClient': RegExp(r'\bHttpClient\b'),
        'HttpServer': RegExp(r'\bHttpServer\b'),
        'RawSocket': RegExp(r'\bRawSocket\b'),
        'ServerSocket': RegExp(r'\bServerSocket\b'),
        'RawDatagramSocket': RegExp(r'\bRawDatagramSocket\b'),
        'Socket': RegExp(r'\bSocket\b'),
        'WebSocket': RegExp(r'\bWebSocket\b'),
        'InternetAddress': RegExp(r'\bInternetAddress\b'),
        'package:http/': RegExp(r'package:http/'),
        'package:dio/': RegExp(r'package:dio/'),
        'dart:html': RegExp(r'dart:html'),
      };

      final violations = <String>[];
      for (final dir in sourceDirs) {
        for (final entity in dir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final content = _stripLineComments(entity.readAsStringSync());
          for (final entry in forbiddenPatterns.entries) {
            if (entry.value.hasMatch(content)) {
              violations.add(
                '${p.relative(entity.path, from: repoRoot)} matched ${entry.key}',
              );
            }
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason: 'Forbidden network references found: $violations',
      );
    });

    test(
      'Coordinator, Index, Documentation, and MCP session execute with zero outbound HTTP',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('zero_egress_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: zero_egress_pkg
environment:
  sdk: "^3.13.4"
''');
        Directory(p.join(tempDir.path, 'lib')).createSync(recursive: true);
        final mainFile = File(p.join(tempDir.path, 'lib', 'main.dart'))
          ..writeAsStringSync('''
class Engine {
  int compute(int x) => x * 2;
}
''');

        await HttpOverrides.runZoned(() async {
          final coordinator = await DartalyzerCoordinator.initialize(
            tempDir.path,
          );
          try {
            final idxRes = await coordinator.index();
            expect(idxRes.isSuccess, isTrue);

            final idx = await coordinator.openIndex();
            try {
              final hits = await idx.searchLexical('Engine');
              expect(hits, isNotEmpty);
            } finally {
              await idx.close();
            }

            mainFile.writeAsStringSync('''
class Engine {
  int compute(int x) => x * 3;
}
''');
            final recon = await coordinator.reconcile();
            expect(recon.isSuccess, isTrue);

            final docs = await coordinator.writeDocumentation();
            expect(docs.writtenFiles, isNotEmpty);

            final status = await coordinator.status();
            expect(status.isReady, isTrue);
          } finally {
            await coordinator.close();
          }

          final session = await McpProjectSession.open(tempDir.path);
          try {
            final mcpStatus = await session.getStatus();
            expect(mcpStatus.isReady, isTrue);
          } finally {
            await session.close();
          }

          final cleaner = await DartalyzerCoordinator.open(tempDir.path);
          try {
            final cleanRes = await cleaner.clean(includeDocs: true);
            expect(cleanRes.cleanedIndex, isTrue);
          } finally {
            await cleaner.close();
          }
        }, createHttpClient: _ForbidNetworkHttpOverrides().createHttpClient);
      },
    );
  });
}
