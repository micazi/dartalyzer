import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/mcp/mcp_server.dart';
import 'package:dartalyzer/src/mcp/protocol/json_rpc_models.dart';
import 'package:dartalyzer/src/mcp/protocol/mcp_models.dart';
import 'package:dartalyzer/src/mcp/session/mcp_project_session.dart';
import 'package:dartalyzer/src/mcp/tools/reconcile_tool.dart';
import 'package:dartalyzer/src/mcp/transport/stdio_mcp_transport.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../test_helpers/cli_test_harness.dart';

void _writeWithFutureMtime(File file, String content, int secondsOffset) {
  file.writeAsStringSync(content);
  file.setLastModifiedSync(
    DateTime.now().add(Duration(seconds: secondsOffset)),
  );
}

Future<List<Map<String, dynamic>>> _runMcpSessionRequests(
  McpProjectSession session,
  List<Map<String, dynamic>> requests,
) async {
  final input = StreamController<List<int>>();
  final output = StreamController<List<int>>();
  final outputBytes = <int>[];
  output.stream.listen(outputBytes.addAll);

  final transport = StdioMcpTransport(input: input.stream, output: output.sink);
  final server = DartalyzerMcpServer(
    transport: transport,
    tools: [ReconcileTool(session)],
  );

  final serveFuture = server.serve();
  for (final req in requests) {
    input.add(utf8.encode('${jsonEncode(req)}\n'));
  }
  await input.close();
  await serveFuture;

  return utf8
      .decode(outputBytes)
      .split('\n')
      .where((l) => l.trim().isNotEmpty)
      .map((l) => jsonDecode(l) as Map<String, dynamic>)
      .toList();
}

void main() {
  group('McpProjectSession, Live Freshness & ReconcileTool', () {
    late Directory tempDir;

    setUp(() {
      tempDir = CliTestHarness.createTempProject(
        name: 'mcp_session_sample',
        files: {
          'lib/service.dart': '''
class Greeter {
  String greet(String name) => 'Hello, \$name';
}
''',
        },
      );
    });

    tearDown(() {
      CliTestHarness.deleteTempProject(tempDir);
    });

    test(
      'coordinator.getIndexStatus(verifyFreshness: true) detects source and manifest staleness without mutating SQLite',
      () async {
        final coordinator = await DartalyzerCoordinator.open(tempDir.path);
        addTearDown(coordinator.close);

        final buildResult = await coordinator.index();
        expect(buildResult.isSuccess, isTrue);

        final currentStatus = await coordinator.getIndexStatus(
          verifyFreshness: true,
        );
        expect(currentStatus.freshness, equals(Freshness.current));

        // Edit Dart source file on disk
        final serviceFile = File(p.join(tempDir.path, 'lib', 'service.dart'));
        _writeWithFutureMtime(serviceFile, '''
class Greeter {
  String greet(String name) => 'Hi, \$name';
  int count() => 1;
}
''', 2);

        // Default verifyFreshness: false still reads persisted metadata
        final persistedOnly = await coordinator.getIndexStatus();
        expect(persistedOnly.freshness, equals(Freshness.current));

        // verifyFreshness: true detects disk delta without mutating SQLite
        final liveStale = await coordinator.getIndexStatus(
          verifyFreshness: true,
        );
        expect(liveStale.freshness, equals(Freshness.stale));

        final index = await coordinator.openIndex();
        try {
          expect(await index.findByName('count'), isEmpty);
        } finally {
          await index.close();
        }

        // Reconcile brings it back to current
        await coordinator.index();
        expect(
          (await coordinator.getIndexStatus(verifyFreshness: true)).freshness,
          equals(Freshness.current),
        );

        // Edit pubspec.yaml (manifest fingerprint change)
        final pubspec = File(p.join(tempDir.path, 'pubspec.yaml'));
        _writeWithFutureMtime(pubspec, '''
name: mcp_session_sample
version: 1.0.1
environment:
  sdk: '>=3.0.0 <4.0.0'
''', 4);

        final manifestStale = await coordinator.getIndexStatus(
          verifyFreshness: true,
        );
        expect(manifestStale.freshness, equals(Freshness.stale));
      },
    );

    test(
      'withIndex throws IndexNotFoundException when missing, tracks stale reads without mutating, and reconciles via ReconcileTool',
      () async {
        final session = await McpProjectSession.open(tempDir.path);
        addTearDown(session.close);

        // 1. Missing index throws IndexNotFoundException
        await expectLater(
          session.withIndex((index, freshness) async => index.metadata),
          throwsA(isA<IndexNotFoundException>()),
        );

        // 2. ReconcileTool builds index on first call
        final tool = ReconcileTool(session);
        final buildRes = await tool.execute({});
        final buildPayload =
            jsonDecode((buildRes.content.single as McpTextContent).text)
                as Map<String, dynamic>;
        expect(buildPayload['operation_kind'], equals('initialBuild'));
        expect(buildPayload['is_success'], isTrue);
        expect(buildPayload['index']['freshness'], equals('current'));
        expect(buildPayload['index']['is_stale'], isFalse);

        // 3. withIndex reports current
        final initialSymbols = await session.withIndex((
          index,
          freshness,
        ) async {
          expect(freshness.isStale, isFalse);
          expect(freshness.warning, isNull);
          return index.findByName('Greeter');
        });
        expect(initialSymbols, hasLength(1));

        // 4. Modify source file -> withIndex reports stale + warning WITHOUT mutating SQLite
        final serviceFile = File(p.join(tempDir.path, 'lib', 'service.dart'));
        _writeWithFutureMtime(serviceFile, '''
class GreeterV2 {
  String greet(String name) => 'Yo, \$name';
}
''', 2);

        await session.withIndex((index, freshness) async {
          expect(freshness.isStale, isTrue);
          expect(freshness.freshness, equals(Freshness.stale));
          expect(freshness.warning, contains('dartalyzer_reconcile'));
          expect(await index.findByName('Greeter'), hasLength(1));
          expect(await index.findByName('GreeterV2'), isEmpty);
        });

        // 5. Incremental ReconcileTool with path_hints updates index to current
        final reconRes = await tool.execute({
          'path_hints': ['lib/service.dart'],
        });
        final reconPayload =
            jsonDecode((reconRes.content.single as McpTextContent).text)
                as Map<String, dynamic>;
        expect(reconPayload['operation_kind'], equals('incrementalReconcile'));
        expect(reconPayload['updated_files'], contains('lib/service.dart'));
        expect(reconPayload['index']['is_stale'], isFalse);

        await session.withIndex((index, freshness) async {
          expect(freshness.isStale, isFalse);
          expect(await index.findByName('GreeterV2'), hasLength(1));
        });

        // 6. force: true triggers fullRebuild
        final forceRes = await tool.execute({'force': true});
        final forcePayload =
            jsonDecode((forceRes.content.single as McpTextContent).text)
                as Map<String, dynamic>;
        expect(forcePayload['operation_kind'], equals('fullRebuild'));
        expect(forcePayload['is_success'], isTrue);
      },
    );

    test(
      'ReconcileTool integrates with DartalyzerMcpServer for validation, errors, and closed session',
      () async {
        final session = await McpProjectSession.open(tempDir.path);

        final responses = await _runMcpSessionRequests(session, [
          {
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {
            'jsonrpc': '2.0',
            'id': 2,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_reconcile',
              'arguments': {'unknown_arg': true},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 3,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_reconcile',
              'arguments': {'force': 'yes'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 4,
            'method': 'tools/call',
            'params': {'name': 'dartalyzer_reconcile'},
          },
        ]);

        expect(responses, hasLength(4));
        expect(
          responses[1]['error']['code'],
          equals(JsonRpcErrorCodes.invalidParams),
        );
        expect(
          responses[2]['error']['code'],
          equals(JsonRpcErrorCodes.invalidParams),
        );
        expect(responses[3]['result'], isA<Map<String, dynamic>>());

        // Idempotent close and closed-session error mapping (-32015)
        await session.close();
        await session.close();
        expect(session.isClosed, isTrue);

        final closedResponses = await _runMcpSessionRequests(session, [
          {
            'jsonrpc': '2.0',
            'id': 10,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {
            'jsonrpc': '2.0',
            'id': 11,
            'method': 'tools/call',
            'params': {'name': 'dartalyzer_reconcile'},
          },
        ]);

        expect(
          closedResponses[1]['error']['code'],
          equals(JsonRpcErrorCodes.coordinatorError),
        );
      },
    );
  });
}
