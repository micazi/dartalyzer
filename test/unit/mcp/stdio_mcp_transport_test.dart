import 'dart:async';
import 'dart:convert';

import 'package:dartalyzer/src/mcp/transport/stdio_mcp_transport.dart';
import 'package:test/test.dart';

final class _BrokenPipeSink implements StreamSink<List<int>> {
  final Completer<void> _doneCompleter = Completer<void>();
  bool throwOnAdd = false;
  bool closed = false;

  void failDone(Object error) {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.completeError(error);
    }
  }

  @override
  void add(List<int> event) {
    if (throwOnAdd) {
      throw StateError('Broken pipe');
    }
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<void> close() async {
    closed = true;
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }

  @override
  Future<void> get done => _doneCompleter.future;
}

void main() {
  group('StdioMcpTransport', () {
    test(
      'handles split multi-byte UTF-8 chunks, CRLF, and blank lines',
      () async {
        final inputController = StreamController<List<int>>();
        final outputController = StreamController<List<int>>();
        outputController.stream.listen((_) {});
        final transport = StdioMcpTransport(
          input: inputController.stream,
          output: outputController.sink,
        );

        final eventsFuture = transport.events.toList();

        // Multi-byte UTF-8 character '€' (0xE2, 0x82, 0xAC) split across chunks
        final line1 = utf8.encode('{"msg":"€"}\r\n\n   \r\n');
        inputController.add(line1.sublist(0, 9)); // splits inside '€'
        inputController.add(line1.sublist(9));
        inputController.add(utf8.encode('{"msg":"ok"}\n'));
        await inputController.close();

        final events = await eventsFuture;
        expect(events, hasLength(2));
        expect((events[0] as McpTransportLine).line, equals('{"msg":"€"}'));
        expect((events[1] as McpTransportLine).line, equals('{"msg":"ok"}'));

        await transport.close();
      },
    );

    test(
      'emits McpTransportDecodeError on invalid UTF-8 without aborting stream',
      () async {
        final inputController = StreamController<List<int>>();
        final outputController = StreamController<List<int>>();
        outputController.stream.listen((_) {});
        final transport = StdioMcpTransport(
          input: inputController.stream,
          output: outputController.sink,
        );

        final eventsFuture = transport.events.toList();
        inputController.add([0xFF, 0xFE, 0x0A]);
        inputController.add(
          utf8.encode('{"jsonrpc":"2.0","id":1,"method":"ping"}\n'),
        );
        await inputController.close();

        final events = await eventsFuture;
        expect(events, hasLength(2));
        expect(events[0], isA<McpTransportDecodeError>());
        expect(
          (events[1] as McpTransportLine).line,
          equals('{"jsonrpc":"2.0","id":1,"method":"ping"}'),
        );

        await transport.close();
      },
    );

    test(
      'serializes concurrent sends, escapes embedded newlines, and drains on close',
      () async {
        final inputController = StreamController<List<int>>();
        inputController.stream.listen((_) {});
        final outputBytes = <int>[];
        final outputController = StreamController<List<int>>();
        outputController.stream.listen(outputBytes.addAll);

        final transport = StdioMcpTransport(
          input: inputController.stream,
          output: outputController.sink,
        );

        await Future.wait([
          transport.send({'id': 1, 'text': 'line1\nline2'}),
          transport.send({'id': 2, 'text': 'second'}),
        ]);
        await transport.close();
        await transport.close(); // idempotent

        final lines = utf8
            .decode(outputBytes)
            .split('\n')
            .where((l) => l.isNotEmpty)
            .toList();
        expect(lines, hasLength(2));
        expect(jsonDecode(lines[0]), equals({'id': 1, 'text': 'line1\nline2'}));
        expect(jsonDecode(lines[1]), equals({'id': 2, 'text': 'second'}));

        await inputController.close();
      },
    );

    test('remains resilient after JsonUnsupportedObjectError', () async {
      final inputController = StreamController<List<int>>();
      inputController.stream.listen((_) {});
      final outputBytes = <int>[];
      final outputController = StreamController<List<int>>();
      outputController.stream.listen(outputBytes.addAll);

      final transport = StdioMcpTransport(
        input: inputController.stream,
        output: outputController.sink,
      );

      expect(
        () => transport.send({'bad': Object()}),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );

      await transport.send({'id': 1, 'ok': true});
      await transport.close();

      expect(utf8.decode(outputBytes).trim(), equals('{"id":1,"ok":true}'));
      await inputController.close();
    });

    test(
      'handles async output.done broken pipe without uncaught errors',
      () async {
        final inputController = StreamController<List<int>>();
        inputController.stream.listen((_) {});
        final brokenSink = _BrokenPipeSink();
        final transport = StdioMcpTransport(
          input: inputController.stream,
          output: brokenSink,
        );

        brokenSink.failDone(StateError('EPIPE'));
        await Future<void>.delayed(Duration.zero);

        await transport.send({'id': 1});
        await transport.close();
        await inputController.close();
      },
    );
  });
}
