import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/coordinator/lock/writer_lock.dart';
import 'package:dartalyzer/src/engines/index_engine/database/database_connection_manager.dart';
import 'package:dartalyzer/src/mcp/mcp_server.dart';
import 'package:dartalyzer/src/mcp/protocol/json_rpc_models.dart';
import 'package:dartalyzer/src/mcp/session/mcp_project_session.dart';
import 'package:dartalyzer/src/mcp/tools/mcp_default_tools.dart';
import 'package:dartalyzer/src/mcp/transport/stdio_mcp_transport.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Future<({Process process, Future<void> Function() release})> _spawnLockHolder(
  String lockFilePath,
) async {
  final scriptDir = Directory.systemTemp.createTempSync('lock_holder_script_');
  final scriptFile = File(p.join(scriptDir.path, 'hold_lock.dart'))
    ..writeAsStringSync('''
import 'dart:async';
import 'dart:io';

Future<void> main(List<String> args) async {
  final file = File(args[0]);
  file.parent.createSync(recursive: true);
  final raf = file.openSync(mode: FileMode.append);
  raf.lockSync(FileLock.exclusive);
  stdout.writeln('LOCKED');
  await stdout.flush();
  await stdin.drain<void>();
  raf.unlockSync();
  raf.closeSync();
}
''');

  final process = await Process.start(Platform.resolvedExecutable, [
    scriptFile.path,
    lockFilePath,
  ]);

  final readyCompleter = Completer<void>();
  final stderrLines = <String>[];
  process.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(stderrLines.add);
  process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(
    (line) {
      if (line.trim() == 'LOCKED' && !readyCompleter.isCompleted) {
        readyCompleter.complete();
      }
    },
  );

  await readyCompleter.future.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      throw StateError(
        'Lock holder child did not signal LOCKED. stderr: ${stderrLines.join('\n')}',
      );
    },
  );

  Future<void> release() async {
    try {
      await process.stdin.close();
      await process.exitCode.timeout(const Duration(seconds: 5));
    } catch (_) {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    } finally {
      if (scriptDir.existsSync()) {
        scriptDir.deleteSync(recursive: true);
      }
    }
  }

  return (process: process, release: release);
}

Future<List<Map<String, dynamic>>> _runMcpServer(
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

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('p9_writer_lock_test_');
    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: lock_test_pkg
environment:
  sdk: "^3.13.4"
''');
    Directory(p.join(tempDir.path, 'lib')).createSync(recursive: true);
    File(p.join(tempDir.path, 'lib', 'sample.dart')).writeAsStringSync('''
class Greeter {
  String greet(String name) => 'Hello, \$name';
}
''');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Phase 9.1 — Cross-Process writer.lock Concurrency', () {
    test(
      'reconcile(), buildIndex(), index(force: true), and clean() reject contention with IndexLockedException and preserve index',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(
          tempDir.path,
        );
        addTearDown(() => coordinator.close());

        final initial = await coordinator.index();
        expect(initial.isSuccess, isTrue);

        final dbFile = File(
          DatabaseConnectionManager.resolveDatabasePath(tempDir.path),
        );
        expect(dbFile.existsSync(), isTrue);

        final lockPath = WriterLock.resolveLockPath(tempDir.path);
        final holder = await _spawnLockHolder(lockPath);
        var released = false;
        addTearDown(() async {
          if (!released) {
            await holder.release();
          }
        });

        // 1. reconcile() throws IndexLockedException
        await expectLater(
          () => coordinator.reconcile(),
          throwsA(isA<IndexLockedException>()),
        );

        // 2. buildIndex() throws IndexLockedException
        await expectLater(
          () => coordinator.buildIndex(),
          throwsA(isA<IndexLockedException>()),
        );

        // 3. index(force: true) throws IndexLockedException
        await expectLater(
          () => coordinator.index(force: true),
          throwsA(isA<IndexLockedException>()),
        );

        // 4. clean() throws IndexLockedException and preserves index.db
        await expectLater(
          () => coordinator.clean(),
          throwsA(isA<IndexLockedException>()),
        );
        expect(dbFile.existsSync(), isTrue);

        // 5. Release lock and verify full recovery
        await holder.release();
        released = true;

        final recovered = await coordinator.index(force: true);
        expect(recovered.isSuccess, isTrue);

        final cleaned = await coordinator.clean();
        expect(cleaned.cleanedIndex, isTrue);
        expect(dbFile.existsSync(), isFalse);
      },
    );

    test(
      'recovers immediately after abrupt holder process crash (SIGKILL)',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(
          tempDir.path,
        );
        addTearDown(() => coordinator.close());

        final initial = await coordinator.index();
        expect(initial.isSuccess, isTrue);

        final lockPath = WriterLock.resolveLockPath(tempDir.path);
        final holder = await _spawnLockHolder(lockPath);
        addTearDown(() async {
          holder.process.kill(ProcessSignal.sigkill);
          await holder.process.exitCode;
        });

        await expectLater(
          () => coordinator.index(force: true),
          throwsA(isA<IndexLockedException>()),
        );

        // Kill holder abruptly
        holder.process.kill(ProcessSignal.sigkill);
        await holder.process.exitCode;

        final recovered = await coordinator.index(force: true);
        expect(recovered.isSuccess, isTrue);
      },
    );

    test(
      'MCP dartalyzer_reconcile surfaces -32005 IndexLockedException while WAL reads succeed',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(
          tempDir.path,
        );
        final initial = await coordinator.index();
        expect(initial.isSuccess, isTrue);
        await coordinator.close();

        final lockPath = WriterLock.resolveLockPath(tempDir.path);
        final holder = await _spawnLockHolder(lockPath);
        addTearDown(() => holder.release());

        final session = await McpProjectSession.open(tempDir.path);
        addTearDown(() => session.close());

        final responses = await _runMcpServer(session, [
          {
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': {
              'protocolVersion': '2025-06-18',
              'capabilities': <String, dynamic>{},
              'clientInfo': {'name': 'lock-test', 'version': '1.0.0'},
            },
          },
          {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
          {
            'jsonrpc': '2.0',
            'id': 2,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_search_symbols',
              'arguments': {'query': 'Greeter'},
            },
          },
          {
            'jsonrpc': '2.0',
            'id': 3,
            'method': 'tools/call',
            'params': {
              'name': 'dartalyzer_reconcile',
              'arguments': {'force': true},
            },
          },
        ]);

        // Read query succeeds under WAL mode even while writer.lock is held
        final searchResp = responses.firstWhere((r) => r['id'] == 2);
        expect(searchResp.containsKey('result'), isTrue);
        expect(searchResp['result']['isError'], isNot(true));

        // Reconcile fails with -32005 IndexLockedException
        final reconcileResp = responses.firstWhere((r) => r['id'] == 3);
        expect(
          reconcileResp['error']['code'],
          equals(JsonRpcErrorCodes.indexLocked),
        );
      },
    );
  });
}
