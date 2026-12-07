import 'dart:async';

import 'package:logging/logging.dart';

import 'errors/mcp_error_mapper.dart';
import 'protocol/json_rpc_models.dart';
import 'protocol/mcp_handler_contracts.dart';
import 'protocol/mcp_models.dart';
import 'transport/stdio_mcp_transport.dart';
import 'validation/mcp_input_validator.dart';

final _log = Logger('dartalyzer.mcp.server');

/// Lifecycle state of a [DartalyzerMcpServer] instance.
enum McpServerState { uninitialized, initialized, ready, closed }

/// Zero-dependency Model Context Protocol (MCP) JSON-RPC 2.0 `stdio` server.
final class DartalyzerMcpServer {
  final McpTransport _transport;
  final McpServerInfo _serverInfo;
  final McpCapabilities _capabilities;
  final Future<void> Function()? _onClose;

  final Map<String, McpToolHandler> _tools = <String, McpToolHandler>{};
  final Map<String, McpResourceHandler> _resources =
      <String, McpResourceHandler>{};

  McpServerState _state = McpServerState.uninitialized;
  bool _hasStarted = false;
  bool _isClosing = false;
  StreamSubscription<McpTransportEvent>? _subscription;
  Completer<void>? _doneCompleter;
  Future<void>? _inFlight;
  Future<void>? _closeFuture;

  /// Creates an MCP server bound to [transport] with optional pre-registered handlers.
  DartalyzerMcpServer({
    required this._transport,
    this._serverInfo = const McpServerInfo(),
    this._capabilities = const McpCapabilities(),
    List<McpToolHandler> tools = const [],
    List<McpResourceHandler> resources = const [],
    this._onClose,
  }) {
    for (final tool in tools) {
      registerTool(tool);
    }
    for (final resource in resources) {
      registerResource(resource);
    }
  }

  /// Current server lifecycle state.
  McpServerState get state => _state;

  /// Registers an [McpToolHandler] before [serve] is called.
  void registerTool(McpToolHandler handler) {
    if (_hasStarted || _state == McpServerState.closed) {
      throw StateError(
        'Cannot register tool "${handler.definition.name}" after server start or close.',
      );
    }
    final name = handler.definition.name;
    if (_tools.containsKey(name)) {
      throw ArgumentError.value(name, 'name', 'Duplicate MCP tool registered.');
    }
    _tools[name] = handler;
  }

  /// Registers an [McpResourceHandler] before [serve] is called.
  void registerResource(McpResourceHandler handler) {
    if (_hasStarted || _state == McpServerState.closed) {
      throw StateError(
        'Cannot register resource "${handler.definition.uri}" after server start or close.',
      );
    }
    final uri = handler.definition.uri;
    if (_resources.containsKey(uri)) {
      throw ArgumentError.value(
        uri,
        'uri',
        'Duplicate MCP resource URI registered.',
      );
    }
    _resources[uri] = handler;
  }

  /// Runs the sequential MCP message dispatch loop until EOF or [close].
  Future<void> serve() async {
    if (_hasStarted || _isClosing || _state == McpServerState.closed) {
      throw StateError('DartalyzerMcpServer.serve() may only be called once.');
    }
    _hasStarted = true;

    final doneCompleter = Completer<void>();
    _doneCompleter = doneCompleter;

    _subscription = _transport.events.listen(
      (event) {
        final sub = _subscription;
        if (sub == null || _isClosing || _state == McpServerState.closed) {
          return;
        }
        sub.pause();

        final active = _handleEvent(event);
        _inFlight = active;
        active.whenComplete(() {
          if (identical(_inFlight, active)) {
            _inFlight = null;
          }
          if (!_isClosing && _state != McpServerState.closed) {
            sub.resume();
          }
        });
      },
      onError: (Object error, StackTrace stackTrace) {
        _log.severe('MCP transport stream error', error, stackTrace);
        if (!doneCompleter.isCompleted) {
          doneCompleter.completeError(error, stackTrace);
        }
      },
      onDone: () async {
        final active = _inFlight;
        if (active != null) {
          await active;
        }
        await close();
        if (!doneCompleter.isCompleted) {
          doneCompleter.complete();
        }
      },
      cancelOnError: true,
    );

    try {
      await doneCompleter.future;
    } finally {
      await close();
    }
  }

  /// Idempotently cancels incoming reads, drains in-flight work, closes
  /// the transport, and invokes [onClose] at most once.
  Future<void> close() {
    return _closeFuture ??= _performClose();
  }

  Future<void> _performClose() async {
    _isClosing = true;

    final sub = _subscription;
    _subscription = null;
    if (sub != null) {
      await sub.cancel();
    }

    final active = _inFlight;
    if (active != null) {
      try {
        await active;
      } catch (_) {}
      _inFlight = null;
    }

    _state = McpServerState.closed;

    try {
      await _transport.close();

      if (_onClose != null) {
        try {
          await _onClose();
        } catch (e, st) {
          _log.warning('Error in MCP server onClose callback', e, st);
        }
      }
    } finally {
      final done = _doneCompleter;
      if (done != null && !done.isCompleted) {
        done.complete();
      }
    }
  }

  Future<void> _handleEvent(McpTransportEvent event) async {
    if (_state == McpServerState.closed) return;

    switch (event) {
      case McpTransportDecodeError(:final message):
        await _sendError(
          null,
          JsonRpcError(code: JsonRpcErrorCodes.parseError, message: message),
        );
        return;
      case McpTransportLine(:final line):
        final parsed = JsonRpcParser.parseLine(line);
        switch (parsed) {
          case JsonRpcParseFailure(
            :final code,
            :final message,
            :final id,
            :final suppressResponse,
          ):
            if (suppressResponse) {
              _log.warning(
                'Suppressed error for malformed notification: $message',
              );
              return;
            }
            await _sendError(id, JsonRpcError(code: code, message: message));
            return;
          case JsonRpcParseSuccess(:final message):
            switch (message) {
              case JsonRpcNotification():
                _handleNotification(message);
                return;
              case JsonRpcRequest():
                await _handleRequest(message);
                return;
            }
        }
    }
  }

  void _handleNotification(JsonRpcNotification notification) {
    switch (notification.method) {
      case 'notifications/initialized':
        if (_state == McpServerState.initialized) {
          _state = McpServerState.ready;
          _log.fine('MCP client sent notifications/initialized; server ready.');
        }
      case 'notifications/cancelled':
        final requestId = notification.params['requestId'];
        final reason = notification.params['reason'];
        _log.fine(
          'Received notifications/cancelled (requestId: $requestId, reason: $reason); '
          'no-op under sequential dispatch.',
        );
      default:
        _log.fine('Ignoring unknown MCP notification: ${notification.method}');
    }
  }

  Future<void> _handleRequest(JsonRpcRequest request) async {
    try {
      final result = await _dispatchRequest(request);
      if (_state == McpServerState.closed) return;
      await _transport.send(
        JsonRpcResponse.success(id: request.id, result: result).toJson(),
      );
    } catch (error, stackTrace) {
      if (_state == McpServerState.closed) return;
      final rpcError = McpErrorMapper.toJsonRpcError(error, stackTrace);
      await _sendError(request.id, rpcError);
    }
  }

  Future<void> _sendError(Object? id, JsonRpcError error) {
    return _transport.send(
      JsonRpcResponse.failure(id: id, error: error).toJson(),
    );
  }

  Future<Map<String, dynamic>> _dispatchRequest(JsonRpcRequest request) async {
    switch (request.method) {
      case 'ping':
        return const <String, dynamic>{};

      case 'initialize':
        if (_state != McpServerState.uninitialized) {
          throw const McpProtocolException(
            code: JsonRpcErrorCodes.invalidRequest,
            message: 'Server has already been initialized.',
          );
        }
        final requestedVersion = McpInputValidator.requireString(
          request.params,
          'protocolVersion',
        );
        final negotiated = McpProtocolVersion.negotiate(requestedVersion);
        _state = McpServerState.initialized;
        return McpInitializeResult(
          protocolVersion: negotiated,
          capabilities: _capabilities,
          serverInfo: _serverInfo,
        ).toJson();

      case 'tools/list':
        _requireInitialized();
        McpInputValidator.optionalString(
          request.params,
          'cursor',
          allowEmpty: true,
        );
        final names = _tools.keys.toList()..sort();
        return {
          'tools': names
              .map((name) => _tools[name]!.definition.toJson())
              .toList(),
        };

      case 'tools/call':
        _requireInitialized();
        final toolName = McpInputValidator.requireString(
          request.params,
          'name',
        );
        final rawArgs = request.params['arguments'];
        final Map<String, dynamic> arguments;
        if (!request.params.containsKey('arguments') || rawArgs == null) {
          arguments = const <String, dynamic>{};
        } else {
          arguments = McpInputValidator.requireObject(
            rawArgs,
            field: 'arguments',
          );
        }

        final handler = _tools[toolName];
        if (handler == null) {
          throw McpValidationException(
            'Unknown tool "$toolName".',
            field: 'name',
          );
        }
        final toolResult = await handler.execute(arguments);
        return toolResult.toJson();

      case 'resources/list':
        _requireInitialized();
        McpInputValidator.optionalString(
          request.params,
          'cursor',
          allowEmpty: true,
        );
        final uris = _resources.keys.toList()..sort();
        return {
          'resources': uris
              .map((uri) => _resources[uri]!.definition.toJson())
              .toList(),
        };

      case 'resources/read':
        _requireInitialized();
        final uri = McpInputValidator.requireString(request.params, 'uri');
        final handler = _resources[uri];
        if (handler == null) {
          throw McpProtocolException(
            code: JsonRpcErrorCodes.resourceNotFound,
            message: 'Resource not found: $uri',
            data: {'uri': uri},
          );
        }
        final content = await handler.read();
        return {
          'contents': [content.toJson()],
        };

      default:
        throw McpProtocolException(
          code: JsonRpcErrorCodes.methodNotFound,
          message: 'Method not found: ${request.method}',
        );
    }
  }

  void _requireInitialized() {
    if (_state == McpServerState.uninitialized) {
      throw const McpProtocolException(
        code: JsonRpcErrorCodes.serverNotInitialized,
        message: 'Server not initialized. Call "initialize" first.',
      );
    }
  }
}
