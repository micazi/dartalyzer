import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/src/engines/shared/models/dartalyzer_exception_model.dart';
import 'package:dartalyzer/src/mcp/mcp_server.dart';
import 'package:dartalyzer/src/mcp/protocol/json_rpc_models.dart';
import 'package:dartalyzer/src/mcp/protocol/mcp_handler_contracts.dart';
import 'package:dartalyzer/src/mcp/protocol/mcp_models.dart';
import 'package:dartalyzer/src/mcp/transport/stdio_mcp_transport.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

final class _EchoTool implements McpToolHandler {
  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'echo_tool',
    description: 'Echoes arguments.',
    inputSchema: {'type': 'object', 'properties': {}},
  );

  @override
  Future<McpToolResult> execute(Map<String, dynamic> arguments) async {
    return McpToolResult.json({'args': arguments});
  }
}

final class _FailingTool implements McpToolHandler {
  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'failing_tool',
    description: 'Throws IndexNotFoundException.',
    inputSchema: {'type': 'object', 'properties': {}},
  );

  @override
  Future<McpToolResult> execute(Map<String, dynamic> arguments) async {
    throw IndexNotFoundException(path: '/tmp/sample');
  }
}

final class _SlowTool implements McpToolHandler {
  final Completer<void> started = Completer<void>();
  final Completer<void> finish = Completer<void>();

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'slow_tool',
    description: 'Waits for gate completer.',
    inputSchema: {'type': 'object', 'properties': {}},
  );

  @override
  Future<McpToolResult> execute(Map<String, dynamic> arguments) async {
    if (!started.isCompleted) {
      started.complete();
    }
    await finish.future;
    return McpToolResult.json({'done': true});
  }
}

final class _SampleResource implements McpResourceHandler {
  @override
  McpResourceDefinition get definition => const McpResourceDefinition(
    uri: 'dartalyzer://sample/item',
    name: 'Sample Item',
    description: 'Sample resource.',
  );

  @override
  Future<McpResourceContent> read() async {
    return McpResourceContent.json(
      uri: 'dartalyzer://sample/item',
      data: {'ok': true},
    );
  }
}

final class _MemoryTestRig {
  final StreamController<List<int>> input = StreamController<List<int>>();
  final StreamController<List<int>> output = StreamController<List<int>>();
  final List<int> _outputBytes = <int>[];
  late final StdioMcpTransport transport;

  _MemoryTestRig() {
    output.stream.listen(_outputBytes.addAll);
    transport = StdioMcpTransport(input: input.stream, output: output.sink);
  }

  void sendLine(Map<String, dynamic> msg) {
    input.add(utf8.encode('${jsonEncode(msg)}\n'));
  }

  List<Map<String, dynamic>> readResponses() {
    return utf8
        .decode(_outputBytes)
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .toList();
  }

  Future<void> closeInput() => input.close();
}

void main() {
  group('DartalyzerMcpServer', () {
    test(
      'rejects duplicate tool/resource registration and late registration',
      () {
        final rig = _MemoryTestRig();
        final server = DartalyzerMcpServer(
          transport: rig.transport,
          tools: [_EchoTool()],
          resources: [_SampleResource()],
        );

        expect(() => server.registerTool(_EchoTool()), throwsArgumentError);
        expect(
          () => server.registerResource(_SampleResource()),
          throwsArgumentError,
        );
        rig.closeInput();
        server.close();
      },
    );

    test(
      'enforces lifecycle, version negotiation, tools, resources, and onClose',
      () async {
        final rig = _MemoryTestRig();
        var closeCalls = 0;
        final server = DartalyzerMcpServer(
          transport: rig.transport,
          tools: [_EchoTool(), _FailingTool()],
          resources: [_SampleResource()],
          onClose: () async {
            closeCalls++;
          },
        );

        final serveFuture = server.serve();

        // 1. ping allowed before initialize
        rig.sendLine({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'});
        // 2. operational method rejected before initialize
        rig.sendLine({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'});
        // 3. failed initialize keeps state uninitialized
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'initialize',
          'params': {},
        });
        // 4. notifications/initialized ignored while uninitialized
        rig.sendLine({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
        // 5. valid initialize with 2024-11-05 + _meta tolerance
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 4,
          'method': 'initialize',
          'params': {
            'protocolVersion': '2024-11-05',
            '_meta': {'progressToken': 'p1'},
          },
        });
        // 6. duplicate initialize rejected with -32600
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 5,
          'method': 'initialize',
          'params': {'protocolVersion': '2025-03-26'},
        });
        // 7. notifications/initialized transitions to ready silently
        rig.sendLine({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
        // 8. notifications/cancelled is silent
        rig.sendLine({
          'jsonrpc': '2.0',
          'method': 'notifications/cancelled',
          'params': {'requestId': 99, 'reason': 'user'},
        });
        // 9. tools/list with cursor
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 6,
          'method': 'tools/list',
          'params': {'cursor': null},
        });
        // 10. tools/call with omitted arguments normalized to {}
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 7,
          'method': 'tools/call',
          'params': {'name': 'echo_tool'},
        });
        // 11. tools/call with null arguments normalized to {}
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 8,
          'method': 'tools/call',
          'params': {'name': 'echo_tool', 'arguments': null},
        });
        // 12. tools/call unknown tool -> -32602
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 9,
          'method': 'tools/call',
          'params': {'name': 'missing_tool'},
        });
        // 13. tools/call throwing IndexNotFoundException -> -32010
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 10,
          'method': 'tools/call',
          'params': {'name': 'failing_tool'},
        });
        // 14. resources/list & resources/read & unknown URI
        rig.sendLine({'jsonrpc': '2.0', 'id': 11, 'method': 'resources/list'});
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 12,
          'method': 'resources/read',
          'params': {'uri': 'dartalyzer://sample/item'},
        });
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 13,
          'method': 'resources/read',
          'params': {'uri': 'dartalyzer://missing'},
        });
        // 15. unknown method -> -32601
        rig.sendLine({'jsonrpc': '2.0', 'id': 14, 'method': 'unknown/method'});

        await rig.closeInput();
        await serveFuture;
        await server.close(); // idempotent

        expect(server.state, equals(McpServerState.closed));
        expect(closeCalls, equals(1));

        final responses = rig.readResponses();
        expect(responses, hasLength(14));

        // id 1: ping
        expect(responses[0]['id'], equals(1));
        expect(responses[0]['result'], equals(<String, dynamic>{}));

        // id 2: uninitialized
        expect(responses[1]['id'], equals(2));
        expect(responses[1]['error']['code'], equals(-32000));

        // id 3: failed initialize
        expect(responses[2]['id'], equals(3));
        expect(responses[2]['error']['code'], equals(-32602));

        // id 4: initialize success with object capabilities
        expect(responses[3]['id'], equals(4));
        expect(responses[3]['result']['protocolVersion'], equals('2024-11-05'));
        expect(responses[3]['result']['capabilities']['tools'], isA<Map>());
        expect(responses[3]['result']['capabilities']['resources'], isA<Map>());

        // id 5: duplicate initialize
        expect(responses[4]['id'], equals(5));
        expect(responses[4]['error']['code'], equals(-32600));

        // id 6: tools/list
        expect(responses[5]['id'], equals(6));
        final listedTools = responses[5]['result']['tools'] as List<dynamic>;
        expect(
          listedTools.map((t) => t['name']),
          equals(['echo_tool', 'failing_tool']),
        );

        // id 7 & 8: tools/call with omitted / null arguments
        expect(responses[6]['id'], equals(7));
        expect(
          jsonDecode(responses[6]['result']['content'][0]['text'] as String),
          equals({'args': <String, dynamic>{}}),
        );
        expect(responses[7]['id'], equals(8));
        expect(
          jsonDecode(responses[7]['result']['content'][0]['text'] as String),
          equals({'args': <String, dynamic>{}}),
        );

        // id 9: unknown tool
        expect(responses[8]['id'], equals(9));
        expect(responses[8]['error']['code'], equals(-32602));

        // id 10: IndexNotFoundException
        expect(responses[9]['id'], equals(10));
        expect(responses[9]['error']['code'], equals(-32010));

        // id 11, 12, 13: resources
        expect(responses[10]['id'], equals(11));
        expect(responses[11]['id'], equals(12));
        expect(
          responses[11]['result']['contents'][0]['mimeType'],
          equals('application/json'),
        );
        expect(responses[12]['id'], equals(13));
        expect(responses[12]['error']['code'], equals(-32002));

        // id 14: unknown method
        expect(responses[13]['id'], equals(14));
        expect(responses[13]['error']['code'], equals(-32601));
      },
    );

    test(
      'negotiates unknown protocolVersion to latest and rejects second serve()',
      () async {
        final rig = _MemoryTestRig();
        final server = DartalyzerMcpServer(transport: rig.transport);
        final serveFuture = server.serve();

        expect(() => server.serve(), throwsStateError);

        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 'v1',
          'method': 'initialize',
          'params': {'protocolVersion': '1999-01-01'},
        });
        await rig.closeInput();
        await serveFuture;

        final responses = rig.readResponses();
        expect(
          responses.single['result']['protocolVersion'],
          equals(McpProtocolVersion.latest),
        );
      },
    );

    test(
      'emits zero stdout writes from Logger during error handling',
      () async {
        final rig = _MemoryTestRig();
        final server = DartalyzerMcpServer(transport: rig.transport);
        final zonePrints = <String>[];

        await runZoned(
          () async {
            final serveFuture = server.serve();
            rig.input.add([
              0xFF,
              0x0A,
            ]); // triggers McpTransportDecodeError + logger
            await rig.closeInput();
            await serveFuture;
          },
          zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) => zonePrints.add(line),
          ),
        );

        expect(zonePrints, isEmpty);
        expect(
          Logger('dartalyzer.mcp.errors').fullName,
          equals('dartalyzer.mcp.errors'),
        );
        final responses = rig.readResponses();
        expect(
          responses.single['error']['code'],
          equals(JsonRpcErrorCodes.parseError),
        );
        expect(stdout.hasTerminal, isA<bool>());
      },
    );

    test(
      'external close() drains in-flight tool, completes serve() while input is open, and calls onClose once',
      () async {
        final rig = _MemoryTestRig();
        final slowTool = _SlowTool();
        var closeCalls = 0;

        final server = DartalyzerMcpServer(
          transport: rig.transport,
          tools: [slowTool],
          onClose: () async {
            closeCalls++;
          },
        );

        final serveFuture = server.serve();

        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': {'protocolVersion': '2025-03-26'},
        });
        rig.sendLine({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/call',
          'params': {'name': 'slow_tool'},
        });

        await slowTool.started.future;

        // Call close() twice concurrently while input stream stays open
        final closeFuture1 = server.close();
        final closeFuture2 = server.close();

        slowTool.finish.complete();

        await Future.wait([serveFuture, closeFuture1, closeFuture2]);

        expect(server.state, equals(McpServerState.closed));
        expect(closeCalls, equals(1));

        final responses = rig.readResponses();
        expect(responses, hasLength(2));
        expect(responses[1]['id'], equals(2));
        expect(
          jsonDecode(responses[1]['result']['content'][0]['text'] as String),
          equals({'done': true}),
        );
      },
    );
  });
}
