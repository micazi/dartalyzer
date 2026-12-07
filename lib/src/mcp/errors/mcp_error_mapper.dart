import 'package:logging/logging.dart';

import '../../engines/shared/models/dartalyzer_exception_model.dart';
import '../protocol/json_rpc_models.dart';
import '../validation/mcp_input_validator.dart';

final _log = Logger('dartalyzer.mcp.errors');

/// Explicit MCP protocol-level exception mapped directly to JSON-RPC errors.
final class McpProtocolException implements Exception {
  /// JSON-RPC error code.
  final int code;

  /// Human-readable error message.
  final String message;

  /// Optional structured JSON-RPC error data.
  final Map<String, dynamic>? data;

  const McpProtocolException({
    required this.code,
    required this.message,
    this.data,
  });

  @override
  String toString() => 'McpProtocolException($code): $message';
}

/// Maps domain, validation, protocol, and unexpected exceptions to [JsonRpcError].
abstract final class McpErrorMapper {
  /// Converts [error] into a structured [JsonRpcError] without leaking stack traces.
  static JsonRpcError toJsonRpcError(Object error, [StackTrace? stackTrace]) {
    if (error is McpValidationException) {
      return JsonRpcError(
        code: JsonRpcErrorCodes.invalidParams,
        message: error.message,
        data: error.field != null ? {'field': error.field} : null,
      );
    }

    if (error is McpProtocolException) {
      return JsonRpcError(
        code: error.code,
        message: error.message,
        data: error.data,
      );
    }

    if (error is DartalyzerException) {
      if (error.cause != null) {
        _log.warning(
          'DartalyzerException (${error.runtimeType}) at ${error.path}: '
          '${error.message} (cause: ${error.cause})',
        );
      }
      return _mapDartalyzerException(error);
    }

    _log.severe('Unhandled MCP server error', error, stackTrace);
    return const JsonRpcError(
      code: JsonRpcErrorCodes.internalError,
      message: 'Internal server error.',
      data: null,
    );
  }

  static JsonRpcError _mapDartalyzerException(DartalyzerException error) {
    final baseData = <String, dynamic>{
      'error_type': '${error.runtimeType}',
      'path': error.path,
    };

    return switch (error) {
      IndexNotFoundException() => JsonRpcError(
        code: JsonRpcErrorCodes.indexNotFound,
        message:
            'No Dartalyzer index found for this project. '
            'Run dartalyzer_reconcile (or "dartalyzer index") to build the index.',
        data: {
          ...baseData,
          'hint': 'Call dartalyzer_reconcile to build or update the index.',
        },
      ),
      IndexLockedException() => JsonRpcError(
        code: JsonRpcErrorCodes.indexLocked,
        message: error.message,
        data: baseData,
      ),
      IndexCorruptException() => JsonRpcError(
        code: JsonRpcErrorCodes.indexCorrupt,
        message: error.message,
        data: baseData,
      ),
      IndexQueryException() => JsonRpcError(
        code: JsonRpcErrorCodes.indexQueryFailed,
        message: error.message,
        data: baseData,
      ),
      ProjectNotFound() ||
      InvalidPubspec() ||
      UnsupportedProject() ||
      PackageConfigurationInvalid() ||
      WorkspaceResolutionFailure() ||
      InvalidConfigurationException() => JsonRpcError(
        code: JsonRpcErrorCodes.projectError,
        message: error.message,
        data: baseData,
      ),
      CoordinatorException() || FilesystemAccessFailure() => JsonRpcError(
        code: JsonRpcErrorCodes.coordinatorError,
        message: error.message,
        data: baseData,
      ),
    };
  }
}
