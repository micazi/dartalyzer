import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../test_helpers/cli_test_harness.dart';

void main() {
  final entrypoint = p.join(Directory.current.path, 'bin', 'dartalyzer.dart');

  late Directory tempDir;

  setUp(() {
    tempDir = CliTestHarness.createTempProject(
      name: 'mcp_stdio_e2e',
      files: {
        'lib/models.dart': '''
class Animal {
  String speak() => '...';
}

class Dog extends Animal {
  @override
  String speak() => 'woof';
}
''',
        'lib/service.dart': '''
import 'models.dart';

String greetDog(Dog dog) {
  return dog.speak();
}

void runGreeting() {
  greetDog(Dog());
}
''',
      },
    );
  });

  tearDown(() {
    CliTestHarness.deleteTempProject(tempDir);
  });

  group('dartalyzer mcp stdio E2E', () {
    test(
      'executes full MCP workflow over stdio with strict stdout isolation',
      () async {
        final process = await Process.start(Platform.resolvedExecutable, [
          entrypoint,
          'mcp',
          '-p',
          tempDir.path,
          '--verbose',
        ], workingDirectory: Directory.current.path);

        final stdoutLines = <String>[];
        final stderrLines = <String>[];
        final pending = <Object?, Completer<Map<String, dynamic>>>{};

        final stdoutSub = process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              if (line.trim().isEmpty) {
                return;
              }
              stdoutLines.add(line);
              final decoded = jsonDecode(line) as Map<String, dynamic>;
              final id = decoded['id'];
              final completer = pending.remove(id);
              completer?.complete(decoded);
            });

        final stderrSub = process.stderr
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(stderrLines.add);

        Future<Map<String, dynamic>> sendRequest(
          int id,
          String method, [
          Map<String, dynamic>? params,
        ]) {
          final completer = Completer<Map<String, dynamic>>();
          pending[id] = completer;
          final payload = <String, dynamic>{
            'jsonrpc': '2.0',
            'id': id,
            'method': method,
            'params': ?params,
          };
          process.stdin.writeln(jsonEncode(payload));
          return completer.future.timeout(const Duration(seconds: 30));
        }

        void sendNotification(String method, [Map<String, dynamic>? params]) {
          final payload = <String, dynamic>{
            'jsonrpc': '2.0',
            'method': method,
            'params': ?params,
          };
          process.stdin.writeln(jsonEncode(payload));
        }

        try {
          // 1. Handshake & ping
          final initResp = await sendRequest(1, 'initialize', {
            'protocolVersion': '2025-03-26',
            'clientInfo': {'name': 'e2e-client', 'version': '1.0.0'},
          });
          final initResult = initResp['result'] as Map<String, dynamic>;
          expect(initResult['protocolVersion'], equals('2025-03-26'));
          expect(
            (initResult['serverInfo'] as Map<String, dynamic>)['name'],
            equals('dartalyzer'),
          );

          sendNotification('notifications/initialized');

          final pingResp = await sendRequest(2, 'ping');
          expect(pingResp['result'], equals(<String, dynamic>{}));

          // 2. List tools & resources
          final toolsListResp = await sendRequest(3, 'tools/list');
          final tools =
              ((toolsListResp['result'] as Map<String, dynamic>)['tools']
                      as List<dynamic>)
                  .cast<Map<String, dynamic>>();
          final toolNames = tools.map((t) => t['name']).toSet();
          expect(
            toolNames,
            equals({
              'dartalyzer_get_project_context',
              'dartalyzer_search_symbols',
              'dartalyzer_get_symbol',
              'dartalyzer_get_callers',
              'dartalyzer_get_callees',
              'dartalyzer_get_references',
              'dartalyzer_get_type_hierarchy',
              'dartalyzer_get_diagnostics',
              'dartalyzer_reconcile',
            }),
          );

          final resourcesListResp = await sendRequest(4, 'resources/list');
          final resources =
              ((resourcesListResp['result']
                          as Map<String, dynamic>)['resources']
                      as List<dynamic>)
                  .cast<Map<String, dynamic>>();
          final resourceUris = resources.map((r) => r['uri']).toSet();
          expect(
            resourceUris,
            equals({
              'dartalyzer://context/project',
              'dartalyzer://context/dependencies',
              'dartalyzer://index/stats',
            }),
          );

          // 3. Missing index yields -32010 before indexing
          final missingStatsResp = await sendRequest(5, 'resources/read', {
            'uri': 'dartalyzer://index/stats',
          });
          expect(
            (missingStatsResp['error'] as Map<String, dynamic>)['code'],
            equals(-32010),
          );

          final missingSearchResp = await sendRequest(6, 'tools/call', {
            'name': 'dartalyzer_search_symbols',
            'arguments': {'query': 'Dog'},
          });
          expect(
            (missingSearchResp['error'] as Map<String, dynamic>)['code'],
            equals(-32010),
          );

          // 4. Build index via dartalyzer_reconcile
          final reconcileResp = await sendRequest(7, 'tools/call', {
            'name': 'dartalyzer_reconcile',
            'arguments': <String, dynamic>{},
          });
          final reconcileResult =
              reconcileResp['result'] as Map<String, dynamic>;
          expect(reconcileResult['isError'], isNot(true));

          // 5. Exercise all 7 read/query tools
          Map<String, dynamic> decodeToolPayload(Map<String, dynamic> resp) {
            final result = resp['result'] as Map<String, dynamic>;
            expect(result['isError'], isNot(true));
            final content = result['content'] as List<dynamic>;
            final text =
                (content.first as Map<String, dynamic>)['text'] as String;
            return jsonDecode(text) as Map<String, dynamic>;
          }

          final ctxPayload = decodeToolPayload(
            await sendRequest(8, 'tools/call', {
              'name': 'dartalyzer_get_project_context',
              'arguments': <String, dynamic>{},
            }),
          );
          expect(ctxPayload['project_name'], equals('mcp_stdio_e2e'));
          expect(ctxPayload['project_root'], equals(tempDir.path));

          final searchPayload = decodeToolPayload(
            await sendRequest(9, 'tools/call', {
              'name': 'dartalyzer_search_symbols',
              'arguments': {'query': 'Dog'},
            }),
          );
          final results = searchPayload['results'] as List<dynamic>;
          expect(results, isNotEmpty);
          final dogSymbol =
              (results.first as Map<String, dynamic>)['symbol']
                  as Map<String, dynamic>;
          final dogId = dogSymbol['id'] as String;

          final symbolPayload = decodeToolPayload(
            await sendRequest(10, 'tools/call', {
              'name': 'dartalyzer_get_symbol',
              'arguments': {'symbol': dogId},
            }),
          );
          final resolvedSymbols = symbolPayload['symbols'] as List<dynamic>;
          expect(resolvedSymbols, isNotEmpty);
          expect(
            (resolvedSymbols.first as Map<String, dynamic>)['name'],
            equals('Dog'),
          );

          final callersPayload = decodeToolPayload(
            await sendRequest(11, 'tools/call', {
              'name': 'dartalyzer_get_callers',
              'arguments': {'target': 'greetDog'},
            }),
          );
          expect(callersPayload['callers'], isA<List<dynamic>>());

          final calleesPayload = decodeToolPayload(
            await sendRequest(12, 'tools/call', {
              'name': 'dartalyzer_get_callees',
              'arguments': {'caller': 'runGreeting'},
            }),
          );
          expect(calleesPayload['callees'], isA<List<dynamic>>());

          final hierarchyPayload = decodeToolPayload(
            await sendRequest(13, 'tools/call', {
              'name': 'dartalyzer_get_type_hierarchy',
              'arguments': {'symbol': 'Dog'},
            }),
          );
          expect(hierarchyPayload['superclass'], isA<Map<String, dynamic>>());

          final diagnosticsPayload = decodeToolPayload(
            await sendRequest(14, 'tools/call', {
              'name': 'dartalyzer_get_diagnostics',
              'arguments': <String, dynamic>{},
            }),
          );
          expect(diagnosticsPayload['diagnostics'], isA<List<dynamic>>());

          // 6. Exercise all 3 resources
          for (var i = 0; i < resourceUris.length; i++) {
            final uri = resourceUris.elementAt(i);
            final resResp = await sendRequest(20 + i, 'resources/read', {
              'uri': uri,
            });
            final contents =
                (resResp['result'] as Map<String, dynamic>)['contents']
                    as List<dynamic>;
            expect(contents, hasLength(1));
            final text =
                (contents.first as Map<String, dynamic>)['text'] as String;
            expect(jsonDecode(text), isA<Map<String, dynamic>>());
          }

          // 7. File modification -> staleness -> dartalyzer_reconcile
          final modelsFile = File(p.join(tempDir.path, 'lib', 'models.dart'));
          await modelsFile.writeAsString('''
${await modelsFile.readAsString()}
class Cat extends Animal {}
''');

          final staleSearch = decodeToolPayload(
            await sendRequest(30, 'tools/call', {
              'name': 'dartalyzer_search_symbols',
              'arguments': {'query': 'Dog'},
            }),
          );
          expect(
            (staleSearch['index'] as Map<String, dynamic>)['is_stale'],
            isTrue,
          );

          await sendRequest(31, 'tools/call', {
            'name': 'dartalyzer_reconcile',
            'arguments': <String, dynamic>{},
          });

          final freshCatSearch = decodeToolPayload(
            await sendRequest(32, 'tools/call', {
              'name': 'dartalyzer_search_symbols',
              'arguments': {'query': 'Cat'},
            }),
          );
          expect(
            (freshCatSearch['index'] as Map<String, dynamic>)['is_stale'],
            isFalse,
          );
          expect(freshCatSearch['results'], isNotEmpty);

          // 8. Protocol & error responses
          final parseErrCompleter = Completer<Map<String, dynamic>>();
          pending[null] = parseErrCompleter;
          process.stdin.writeln('{not valid json');
          final parseErrResp = await parseErrCompleter.future.timeout(
            const Duration(seconds: 15),
          );
          expect(
            (parseErrResp['error'] as Map<String, dynamic>)['code'],
            equals(-32700),
          );

          final unknownMethodResp = await sendRequest(40, 'unknown/method');
          expect(
            (unknownMethodResp['error'] as Map<String, dynamic>)['code'],
            equals(-32601),
          );

          final invalidParamsResp = await sendRequest(41, 'tools/call', {
            'arguments': <String, dynamic>{},
          });
          expect(
            (invalidParamsResp['error'] as Map<String, dynamic>)['code'],
            equals(-32602),
          );

          final unknownResourceResp = await sendRequest(42, 'resources/read', {
            'uri': 'dartalyzer://unknown/resource',
          });
          expect(
            (unknownResourceResp['error'] as Map<String, dynamic>)['code'],
            equals(-32002),
          );

          // 9. Clean EOF shutdown
          await process.stdin.close();
          final exitCode = await process.exitCode.timeout(
            const Duration(seconds: 15),
          );
          expect(exitCode, equals(0));

          // 10. Strict stdout isolation check (even under --verbose)
          expect(stdoutLines, isNotEmpty);
          for (final line in stdoutLines) {
            final parsed = jsonDecode(line);
            expect(parsed, isA<Map<String, dynamic>>());
            expect((parsed as Map<String, dynamic>)['jsonrpc'], equals('2.0'));
          }
          expect(stderrLines, isNotEmpty);
        } finally {
          await stdoutSub.cancel();
          await stderrSub.cancel();
          process.kill();
        }
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test(
      'exits non-zero with stderr message and empty stdout on invalid path',
      () async {
        final invalidPath = p.join(tempDir.path, 'missing_project');
        final result = await Process.run(Platform.resolvedExecutable, [
          entrypoint,
          'mcp',
          '-p',
          invalidPath,
        ], workingDirectory: Directory.current.path);

        expect(result.exitCode, isNot(equals(0)));
        expect(result.stdout.toString(), isEmpty);
        expect(result.stderr.toString(), contains('MCP server error:'));
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  });
}
