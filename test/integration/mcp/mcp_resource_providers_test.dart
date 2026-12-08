import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/src/mcp/mcp_server.dart';
import 'package:dartalyzer/src/mcp/protocol/json_rpc_models.dart';
import 'package:dartalyzer/src/mcp/resources/mcp_default_resources.dart';
import 'package:dartalyzer/src/mcp/session/mcp_project_session.dart';
import 'package:dartalyzer/src/mcp/tools/mcp_default_tools.dart';
import 'package:dartalyzer/src/mcp/transport/stdio_mcp_transport.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../test_helpers/cli_test_harness.dart';

Future<List<Map<String, dynamic>>> _runServer(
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
    tools: createDefaultMcpTools(session),
    resources: createDefaultMcpResources(session),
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

Map<String, dynamic> _resourceJson(Map<String, dynamic> rpcResponse) {
  expect(rpcResponse.containsKey('result'), isTrue, reason: '$rpcResponse');
  final contents = rpcResponse['result']['contents'] as List<dynamic>;
  expect(contents, hasLength(1));
  expect(contents.first['mimeType'], equals('application/json'));
  return jsonDecode(contents.first['text'] as String) as Map<String, dynamic>;
}

void main() {
  group('MCP Resource Providers (Task 6.4)', () {
    late Directory tempDir;

    setUp(() {
      tempDir = CliTestHarness.createTempProject(
        name: 'mcp_resources_sample',
        files: {
          'pubspec.yaml': '''
name: mcp_resources_sample
version: 0.2.0
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  path: ^1.9.0
''',
          'lib/sample.dart': '''
class SampleService {
  int value() => 42;
}
''',
        },
      );
    });

    tearDown(() {
      CliTestHarness.deleteTempProject(tempDir);
    });

    test(
      'lists all 3 resources, reads pre/post-index payloads, detects staleness, and handles unknown URI',
      () async {
        final session = await McpProjectSession.open(tempDir.path);
        addTearDown(session.close);

        // 1. Pre-index: list, read project & dependencies, index/stats -> -32010, unknown -> -32002
        final preResponses = await _runServer(session, [
          {
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {'jsonrpc': '2.0', 'id': 2, 'method': 'resources/list'},
          {
            'jsonrpc': '2.0',
            'id': 3,
            'method': 'resources/read',
            'params': {'uri': 'dartalyzer://context/project'},
          },
          {
            'jsonrpc': '2.0',
            'id': 4,
            'method': 'resources/read',
            'params': {'uri': 'dartalyzer://context/dependencies'},
          },
          {
            'jsonrpc': '2.0',
            'id': 5,
            'method': 'resources/read',
            'params': {'uri': 'dartalyzer://index/stats'},
          },
          {
            'jsonrpc': '2.0',
            'id': 6,
            'method': 'resources/read',
            'params': {'uri': 'dartalyzer://unknown/uri'},
          },
        ]);

        final listedUris =
            (preResponses[1]['result']['resources'] as List<dynamic>)
                .map((r) => r['uri'] as String)
                .toList();
        expect(
          listedUris,
          equals([
            'dartalyzer://context/dependencies',
            'dartalyzer://context/project',
            'dartalyzer://index/stats',
          ]),
        );

        final projectJson = _resourceJson(preResponses[2]);
        expect(projectJson['project_name'], equals('mcp_resources_sample'));
        expect(projectJson['index_status']['exists'], isFalse);

        final depsJson = _resourceJson(preResponses[3]);
        expect(depsJson['project_name'], equals('mcp_resources_sample'));
        expect(
          (depsJson['declared_dependencies'] as List<dynamic>).any(
            (d) => d['name'] == 'path',
          ),
          isTrue,
        );

        expect(
          preResponses[4]['error']['code'],
          equals(JsonRpcErrorCodes.indexNotFound),
        );
        expect(
          preResponses[5]['error']['code'],
          equals(JsonRpcErrorCodes.resourceNotFound),
        );

        // 2. Build index and read dartalyzer://index/stats
        await session.reconcile();
        final postResponses = await _runServer(session, [
          {
            'jsonrpc': '2.0',
            'id': 10,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {
            'jsonrpc': '2.0',
            'id': 11,
            'method': 'resources/read',
            'params': {'uri': 'dartalyzer://index/stats'},
          },
        ]);

        final statsJson = _resourceJson(postResponses[1]);
        expect(statsJson['statistics']['file_count'], equals(1));
        expect(statsJson['statistics']['symbol_count'], greaterThan(0));
        expect(statsJson['index']['is_stale'], isFalse);

        // 3. Edit file -> index/stats surfaces live staleness warning
        final sampleFile = File(p.join(tempDir.path, 'lib', 'sample.dart'));
        sampleFile.writeAsStringSync(
          '${sampleFile.readAsStringSync()}\n// edited\n',
        );
        sampleFile.setLastModifiedSync(
          DateTime.now().add(const Duration(seconds: 2)),
        );

        final staleResponses = await _runServer(session, [
          {
            'jsonrpc': '2.0',
            'id': 20,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {
            'jsonrpc': '2.0',
            'id': 21,
            'method': 'resources/read',
            'params': {'uri': 'dartalyzer://index/stats'},
          },
        ]);

        final staleJson = _resourceJson(staleResponses[1]);
        expect(staleJson['index']['is_stale'], isTrue);
        expect(staleJson['index']['warning'], contains('dartalyzer_reconcile'));
      },
    );
  });
}
