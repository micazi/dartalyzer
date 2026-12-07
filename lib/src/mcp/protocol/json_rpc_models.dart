import 'dart:convert';

/// Standard JSON-RPC 2.0, MCP, and Dartalyzer-specific error codes.
abstract final class JsonRpcErrorCodes {
  /// Invalid JSON was received by the server.
  static const int parseError = -32700;

  /// The JSON sent is not a valid Request object.
  static const int invalidRequest = -32600;

  /// The method does not exist / is not available.
  static const int methodNotFound = -32601;

  /// Invalid method parameter(s).
  static const int invalidParams = -32602;

  /// Internal JSON-RPC error.
  static const int internalError = -32603;

  /// Request received before MCP initialization completed.
  static const int serverNotInitialized = -32000;

  /// Requested MCP resource URI was not found.
  static const int resourceNotFound = -32002;

  /// Persistent SQLite index does not exist on disk.
  static const int indexNotFound = -32010;

  /// Index database is locked by another writer.
  static const int indexLocked = -32011;

  /// Index database is corrupted or has an incompatible schema.
  static const int indexCorrupt = -32012;

  /// Index SQL or FTS5 query failed.
  static const int indexQueryFailed = -32013;

  /// Project discovery, manifest, or configuration error.
  static const int projectError = -32014;

  /// Coordinator lifecycle or filesystem access failure.
  static const int coordinatorError = -32015;
}

/// Structured JSON-RPC 2.0 error payload.
final class JsonRpcError {
  /// Numeric error code.
  final int code;

  /// Short human-readable description of the error.
  final String message;

  /// Optional structured error metadata.
  final Map<String, dynamic>? data;

  const JsonRpcError({required this.code, required this.message, this.data});

  /// Serializes this error into a JSON-RPC 2.0 error object.
  Map<String, dynamic> toJson() => {
    'code': code,
    'message': message,
    if (data != null) 'data': data,
  };
}

/// Base class for incoming JSON-RPC 2.0 messages.
sealed class JsonRpcMessage {
  /// JSON-RPC method name.
  String get method;

  /// Normalized parameter map (empty if omitted or null).
  Map<String, dynamic> get params;

  const JsonRpcMessage();
}

/// Incoming JSON-RPC 2.0 request expecting a correlated response.
final class JsonRpcRequest extends JsonRpcMessage {
  /// Request identifier (`String` or `int`).
  final Object id;

  @override
  final String method;

  @override
  final Map<String, dynamic> params;

  JsonRpcRequest({
    required this.id,
    required this.method,
    this.params = const <String, dynamic>{},
  }) : assert(id is String || id is int, 'Request id must be String or int.');
}

/// Incoming JSON-RPC 2.0 notification (no response may be emitted).
final class JsonRpcNotification extends JsonRpcMessage {
  @override
  final String method;

  @override
  final Map<String, dynamic> params;

  const JsonRpcNotification({
    required this.method,
    this.params = const <String, dynamic>{},
  });
}

/// Outgoing JSON-RPC 2.0 response envelope.
final class JsonRpcResponse {
  /// Correlated request identifier (`String`, `int`, or `null` for parse/id errors).
  final Object? id;

  /// Result payload on success; `null` on failure.
  final Map<String, dynamic>? result;

  /// Error payload on failure; `null` on success.
  final JsonRpcError? error;

  JsonRpcResponse.success({
    required Object this.id,
    required Map<String, dynamic> this.result,
  }) : error = null {
    if (id is! String && id is! int) {
      throw ArgumentError.value(id, 'id', 'Success id must be String or int.');
    }
  }

  JsonRpcResponse.failure({required this.id, required JsonRpcError this.error})
    : result = null {
    if (id != null && id is! String && id is! int) {
      throw ArgumentError.value(
        id,
        'id',
        'Failure id must be null, String, or int.',
      );
    }
  }

  /// Serializes this response into a JSON-RPC 2.0 object.
  Map<String, dynamic> toJson() => {
    'jsonrpc': '2.0',
    'id': id,
    if (error != null) 'error': error!.toJson() else 'result': result,
  };
}

/// Result of parsing a single JSON-RPC 2.0 line.
sealed class JsonRpcParseResult {
  const JsonRpcParseResult();
}

/// Successful parse yielding a validated [JsonRpcMessage].
final class JsonRpcParseSuccess extends JsonRpcParseResult {
  /// Parsed request or notification.
  final JsonRpcMessage message;

  const JsonRpcParseSuccess(this.message);
}

/// Parse or envelope validation failure with protocol error details.
final class JsonRpcParseFailure extends JsonRpcParseResult {
  /// JSON-RPC 2.0 error code (`-32700`, `-32600`, or `-32602`).
  final int code;

  /// Human-readable error message.
  final String message;

  /// Best-effort extracted request `id` (`String`, `int`, or `null`).
  final Object? id;

  /// Whether a response must be suppressed (e.g. malformed notification).
  final bool suppressResponse;

  const JsonRpcParseFailure({
    required this.code,
    required this.message,
    required this.id,
    required this.suppressResponse,
  });
}

/// Strict parser for newline-delimited JSON-RPC 2.0 messages.
abstract final class JsonRpcParser {
  /// Parses a single JSON-RPC 2.0 line into [JsonRpcParseSuccess] or [JsonRpcParseFailure].
  static JsonRpcParseResult parseLine(String line) {
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return const JsonRpcParseFailure(
        code: JsonRpcErrorCodes.parseError,
        message: 'Parse error: invalid JSON.',
        id: null,
        suppressResponse: false,
      );
    } catch (_) {
      return const JsonRpcParseFailure(
        code: JsonRpcErrorCodes.parseError,
        message: 'Parse error: invalid JSON.',
        id: null,
        suppressResponse: false,
      );
    }

    if (decoded is! Map<String, dynamic>) {
      return const JsonRpcParseFailure(
        code: JsonRpcErrorCodes.invalidRequest,
        message: 'Invalid Request: expected a single JSON-RPC object.',
        id: null,
        suppressResponse: false,
      );
    }

    final hasId = decoded.containsKey('id');
    Object? extractedId;
    if (hasId) {
      final rawId = decoded['id'];
      if (rawId is String || rawId is int) {
        extractedId = rawId;
      } else {
        return const JsonRpcParseFailure(
          code: JsonRpcErrorCodes.invalidRequest,
          message: 'Invalid Request: "id" must be a string or integer.',
          id: null,
          suppressResponse: false,
        );
      }
    }

    if (decoded['jsonrpc'] != '2.0') {
      return JsonRpcParseFailure(
        code: JsonRpcErrorCodes.invalidRequest,
        message: 'Invalid Request: "jsonrpc" must equal "2.0".',
        id: extractedId,
        suppressResponse: false,
      );
    }

    final rawMethod = decoded['method'];
    if (rawMethod is! String || rawMethod.trim().isEmpty) {
      return JsonRpcParseFailure(
        code: JsonRpcErrorCodes.invalidRequest,
        message: 'Invalid Request: "method" must be a non-empty string.',
        id: extractedId,
        suppressResponse: false,
      );
    }

    final rawParams = decoded['params'];
    final Map<String, dynamic> params;
    if (!decoded.containsKey('params') || rawParams == null) {
      params = const <String, dynamic>{};
    } else if (rawParams is Map<String, dynamic>) {
      params = rawParams;
    } else {
      return JsonRpcParseFailure(
        code: JsonRpcErrorCodes.invalidParams,
        message: 'Invalid params: "params" must be a JSON object.',
        id: extractedId,
        suppressResponse: !hasId,
      );
    }

    if (hasId) {
      return JsonRpcParseSuccess(
        JsonRpcRequest(id: extractedId!, method: rawMethod, params: params),
      );
    }

    return JsonRpcParseSuccess(
      JsonRpcNotification(method: rawMethod, params: params),
    );
  }
}
