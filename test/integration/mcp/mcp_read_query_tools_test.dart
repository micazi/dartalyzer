import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/src/mcp/mcp_server.dart';
import 'package:dartalyzer/src/mcp/protocol/json_rpc_models.dart';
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

Map<String, dynamic> _toolJson(Map<String, dynamic> rpcResponse) {
  expect(rpcResponse.containsKey('result'), isTrue, reason: '$rpcResponse');
  final content = rpcResponse['result']['content'] as List<dynamic>;
  return jsonDecode(content.first['text'] as String) as Map<String, dynamic>;
}

void main() {
  group('MCP Read/Query Tools (Task 6.3)', () {
    late Directory tempDir;

    setUp(() {
      tempDir = CliTestHarness.createTempProject(
        name: 'mcp_tools_sample',
        files: {
          'lib/vehicle.dart': '''
abstract class Vehicle {
  void drive();
}

class Engine {
  void start() {}
}

class Car extends Vehicle {
  final Engine _engine = Engine();

  @override
  void drive() {
    _engine.start();
  }
}

class ElectricCar implements Vehicle {
  @override
  void drive() {}
}

void runTrip() {
  final car = Car();
  car.drive();
}
''',
          'lib/broken.dart': '''
void brokenFn() {
  int invalid = 'not_an_int';
}
''',
        },
      );
    });

    tearDown(() {
      CliTestHarness.deleteTempProject(tempDir);
    });

    test(
      'tools/list exposes exact 8 approved tools and enforces pre-index errors',
      () async {
        final session = await McpProjectSession.open(tempDir.path);
        addTearDown(session.close);

        final responses = await _runServer(session, [
          {
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
          {
            'jsonrpc': '2.0',
            'id': 3,
            'method': 'tools/call',
            'params': {'name': 'dartalyzer_get_project_context'},
          },
          {
            'jsonrpc': '2.0',
            'id': 4,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_search_symbols',
              'arguments': {'query': 'Vehicle'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 5,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_symbol',
              'arguments': {'symbol': 'Vehicle'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 6,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_callers',
              'arguments': {'target': 'start'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 7,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_callees',
              'arguments': {'caller': 'runTrip'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 8,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_type_hierarchy',
              'arguments': {'symbol': 'Car'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 9,
            'method': 'tools/call',
            'params': {'name': 'dartalyzer_get_diagnostics'},
          },
        ]);

        final listed = (responses[1]['result']['tools'] as List<dynamic>)
            .map((t) => t['name'] as String)
            .toList();
        expect(
          listed,
          equals([
            'dartalyzer_get_callees',
            'dartalyzer_get_callers',
            'dartalyzer_get_diagnostics',
            'dartalyzer_get_project_context',
            'dartalyzer_get_references',
            'dartalyzer_get_symbol',
            'dartalyzer_get_type_hierarchy',
            'dartalyzer_reconcile',
            'dartalyzer_search_symbols',
          ]),
        );

        // BR-011: no admin/write tools
        for (final forbidden in ['init', 'clean', 'docs', 'write', 'edit']) {
          expect(listed.any((n) => n.contains(forbidden)), isFalse);
        }

        // get_project_context works before index build
        final ctx = _toolJson(responses[2]);
        expect(ctx['project_name'], equals('mcp_tools_sample'));
        expect(ctx['index_status']['exists'], isFalse);
        expect(ctx['index']['is_stale'], isTrue);

        // Index-backed tools return -32010 before index build
        for (var i = 3; i <= 8; i++) {
          expect(
            responses[i]['error']['code'],
            equals(JsonRpcErrorCodes.indexNotFound),
            reason: 'response[$i] should be -32010',
          );
        }
      },
    );

    test(
      'executes all 7 read/query tools, detects staleness, corrupt DB, and invalid params',
      () async {
        final session = await McpProjectSession.open(tempDir.path);
        addTearDown(session.close);

        // Build index and query all 7 tools
        final responses = await _runServer(session, [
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
            'params': {'name': 'dartalyzer_reconcile'},
          },
          {
            'jsonrpc': '2.0',
            'id': 3,
            'method': 'tools/call',
            'params': {'name': 'dartalyzer_get_project_context'},
          },
          {
            'jsonrpc': '2.0',
            'id': 4,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_search_symbols',
              'arguments': {'query': 'ElectricCar', 'limit': 5, 'offset': 0},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 5,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_symbol',
              'arguments': {'symbol': 'Car'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 6,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_callers',
              'arguments': {'target': 'start'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 7,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_callees',
              'arguments': {'caller': 'runTrip'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 8,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_type_hierarchy',
              'arguments': {'symbol': 'Vehicle'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 9,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_diagnostics',
              'arguments': {
                'severity': 'error',
                'file_path': 'lib/broken.dart',
              },
            },
          },
          // Validation errors (-32602)
          {
            'jsonrpc': '2.0',
            'id': 10,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_project_context',
              'arguments': {'unexpected': 1},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 11,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_search_symbols',
              'arguments': {'query': 'Car', 'limit': 999},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 12,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_diagnostics',
              'arguments': {'severity': 'fatal'},
            },
          },
        ]);

        // 3: get_project_context
        final ctx = _toolJson(responses[2]);
        expect(ctx['index_status']['exists'], isTrue);
        expect(ctx['index']['is_stale'], isFalse);

        // 4: search_symbols
        final search = _toolJson(responses[3]);
        expect(search['count'], greaterThanOrEqualTo(1));
        expect(
          (search['results'] as List<dynamic>).any(
            (r) => r['symbol']['name'] == 'ElectricCar',
          ),
          isTrue,
        );
        expect(search['index']['is_stale'], isFalse);

        // 5: get_symbol
        final symPayload = _toolJson(responses[4]);
        final carId = symPayload['symbols'][0]['id'] as String;
        expect(symPayload['symbols'][0]['name'], equals('Car'));

        // Canonical ID lookup via get_symbol
        final canonicalRes = await _runServer(session, [
          {
            'jsonrpc': '2.0',
            'id': 100,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {
            'jsonrpc': '2.0',
            'id': 101,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_symbol',
              'arguments': {'symbol': carId},
            },
          },
        ]);
        expect(_toolJson(canonicalRes[1])['symbols'][0]['id'], equals(carId));

        // 6: get_callers
        final callers = _toolJson(responses[5]);
        expect(
          (callers['callers'] as List<dynamic>).any(
            (c) => c['name'] == 'drive',
          ),
          isTrue,
        );
        expect((callers['call_sites'] as List<dynamic>), isNotEmpty);

        // 7: get_callees
        final callees = _toolJson(responses[6]);
        expect(
          (callees['callees'] as List<dynamic>).any(
            (c) => c['name'] == 'drive',
          ),
          isTrue,
        );

        // 8: get_type_hierarchy
        final hierarchy = _toolJson(responses[7]);
        expect(
          (hierarchy['subclasses'] as List<dynamic>).any(
            (s) => s['name'] == 'Car',
          ),
          isTrue,
        );
        expect(
          (hierarchy['implementations'] as List<dynamic>).any(
            (i) => i['name'] == 'ElectricCar',
          ),
          isTrue,
        );

        // 9: get_diagnostics
        final diags = _toolJson(responses[8]);
        expect(diags['count'], greaterThanOrEqualTo(1));
        expect(diags['diagnostics'][0]['severity'], equals('error'));

        // 10-12: invalid params -> -32602
        expect(
          responses[9]['error']['code'],
          equals(JsonRpcErrorCodes.invalidParams),
        );
        expect(
          responses[10]['error']['code'],
          equals(JsonRpcErrorCodes.invalidParams),
        );
        expect(
          responses[11]['error']['code'],
          equals(JsonRpcErrorCodes.invalidParams),
        );

        // Edit file on disk -> read tool surfaces live staleness warning
        final vehicleFile = File(p.join(tempDir.path, 'lib', 'vehicle.dart'));
        vehicleFile.writeAsStringSync(
          '${vehicleFile.readAsStringSync()}\n// edited\n',
        );
        vehicleFile.setLastModifiedSync(
          DateTime.now().add(const Duration(seconds: 2)),
        );

        final staleRes = await _runServer(session, [
          {
            'jsonrpc': '2.0',
            'id': 200,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {
            'jsonrpc': '2.0',
            'id': 201,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_symbol',
              'arguments': {'symbol': 'Car'},
            },
          },
        ]);
        final stalePayload = _toolJson(staleRes[1]);
        expect(stalePayload['index']['is_stale'], isTrue);
        expect(
          stalePayload['index']['warning'],
          contains('dartalyzer_reconcile'),
        );

        // Corrupt SQLite DB -> surfaces -32012 IndexCorruptException (REV-6.2-01)
        final dbFile = File(
          p.join(tempDir.path, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        dbFile.writeAsStringSync('not a valid sqlite database');

        final corruptRes = await _runServer(session, [
          {
            'jsonrpc': '2.0',
            'id': 300,
            'method': 'initialize',
            'params': {'protocolVersion': '2025-03-26'},
          },
          {
            'jsonrpc': '2.0',
            'id': 301,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_get_symbol',
              'arguments': {'symbol': 'Car'},
            },
          },
        ]);
        expect(
          corruptRes[1]['error']['code'],
          equals(JsonRpcErrorCodes.indexCorrupt),
        );
      },
    );
  });
}
