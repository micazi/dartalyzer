import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

final _log = Logger('dartalyzer.mcp.transport');

/// Event emitted by an [McpTransport] incoming message stream.
sealed class McpTransportEvent {
  const McpTransportEvent();
}

/// A single decoded non-empty JSON-RPC line from the transport.
final class McpTransportLine extends McpTransportEvent {
  /// Raw trimmed line payload.
  final String line;

  const McpTransportLine(this.line);
}

/// A UTF-8 decoding failure for an incoming transport line.
final class McpTransportDecodeError extends McpTransportEvent {
  /// Human-readable decode failure description.
  final String message;

  const McpTransportDecodeError(this.message);
}

/// Transport abstraction for newline-delimited MCP JSON-RPC communication.
abstract interface class McpTransport {
  /// Incoming transport events (lines and non-fatal decode errors).
  Stream<McpTransportEvent> get events;

  /// Serializes and sends a single JSON-RPC message over the transport.
  Future<void> send(Map<String, dynamic> message);

  /// Drains pending writes and closes the transport idempotently.
  Future<void> close();
}

/// Newline-delimited UTF-8 `stdio` implementation of [McpTransport].
final class StdioMcpTransport implements McpTransport {
  final Stream<List<int>> _input;
  final StreamSink<List<int>> _output;
  final bool _closeOutput;

  Future<void> _writeChain = Future<void>.value();
  bool _isClosing = false;
  bool _isClosed = false;
  bool _isOutputClosed = false;
  Future<void>? _closeFuture;

  /// Creates a `stdio` transport, defaulting to process [stdin] and [stdout].
  StdioMcpTransport({
    Stream<List<int>>? input,
    StreamSink<List<int>>? output,
    bool? closeOutput,
  }) : _input = input ?? stdin,
       _output = output ?? stdout,
       _closeOutput = closeOutput ?? (output != null) {
    _output.done.then<void>(
      (_) {
        _isOutputClosed = true;
      },
      onError: (Object error, StackTrace stackTrace) {
        _isOutputClosed = true;
        _log.warning('MCP output stream closed with error', error, stackTrace);
      },
    );
  }

  @override
  Stream<McpTransportEvent> get events {
    final buffer = <int>[];
    StreamSubscription<List<int>>? inputSub;
    late final StreamController<McpTransportEvent> controller;

    controller = StreamController<McpTransportEvent>(
      onListen: () {
        inputSub = _input.listen(
          (chunk) {
            for (final byte in chunk) {
              if (byte == 0x0A) {
                final event = _decodeBuffer(buffer);
                buffer.clear();
                if (event != null) {
                  controller.add(event);
                }
              } else {
                buffer.add(byte);
              }
            }
          },
          onError: controller.addError,
          onDone: () {
            if (buffer.isNotEmpty) {
              final event = _decodeBuffer(buffer);
              buffer.clear();
              if (event != null) {
                controller.add(event);
              }
            }
            unawaited(controller.close());
          },
          cancelOnError: true,
        );
      },
      onPause: () => inputSub?.pause(),
      onResume: () => inputSub?.resume(),
      onCancel: () {
        buffer.clear();
        return inputSub?.cancel();
      },
    );

    return controller.stream;
  }

  McpTransportEvent? _decodeBuffer(List<int> bytes) {
    var end = bytes.length;
    if (end > 0 && bytes[end - 1] == 0x0D) {
      end--;
    }
    if (end == 0) return null;

    final slice = end == bytes.length ? bytes : bytes.sublist(0, end);
    try {
      final line = utf8.decode(slice, allowMalformed: false);
      if (line.trim().isEmpty) return null;
      return McpTransportLine(line);
    } on FormatException catch (e) {
      _log.warning('Invalid UTF-8 sequence received on MCP input: $e');
      return const McpTransportDecodeError(
        'Parse error: invalid UTF-8 byte sequence.',
      );
    }
  }

  @override
  Future<void> send(Map<String, dynamic> message) {
    if (_isClosing || _isClosed || _isOutputClosed) {
      return Future<void>.value();
    }

    // Encode synchronously before queueing so JsonUnsupportedObjectError never
    // enters or poisons the serialized write chain.
    final encoded = jsonEncode(message);
    final payload = utf8.encode('$encoded\n');

    final next = _writeChain.then((_) async {
      if (_isClosed || _isOutputClosed) return;
      try {
        final sink = _output;
        sink.add(payload);
        if (sink is IOSink) {
          await sink.flush();
        }
      } catch (e, st) {
        _isOutputClosed = true;
        _log.warning('Failed writing MCP response to output sink', e, st);
      }
    });

    _writeChain = next.catchError((Object _, StackTrace _) {});
    return next;
  }

  @override
  Future<void> close() {
    return _closeFuture ??= _performClose();
  }

  Future<void> _performClose() async {
    if (_isClosed) return;
    _isClosing = true;
    await _writeChain;
    _isClosed = true;
    if (_closeOutput && !_isOutputClosed) {
      try {
        await _output.close();
      } catch (e, st) {
        _log.warning('Error closing MCP output sink', e, st);
      } finally {
        _isOutputClosed = true;
      }
    }
  }
}
