import 'package:dartalyzer/src/engines/shared/models/dartalyzer_exception_model.dart';
import 'package:dartalyzer/src/mcp/errors/mcp_error_mapper.dart';
import 'package:dartalyzer/src/mcp/protocol/json_rpc_models.dart';
import 'package:dartalyzer/src/mcp/validation/mcp_input_validator.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

void main() {
  group('McpErrorMapper', () {
    test('maps McpValidationException to -32602 with optional field', () {
      final err = McpErrorMapper.toJsonRpcError(
        const McpValidationException('Invalid limit', field: 'limit'),
      );

      expect(err.code, equals(JsonRpcErrorCodes.invalidParams));
      expect(err.message, equals('Invalid limit'));
      expect(err.data, equals({'field': 'limit'}));
    });

    test('maps McpProtocolException preserving code, message, and data', () {
      final err = McpErrorMapper.toJsonRpcError(
        const McpProtocolException(
          code: JsonRpcErrorCodes.resourceNotFound,
          message: 'Unknown resource',
          data: {'uri': 'dartalyzer://unknown'},
        ),
      );

      expect(err.code, equals(JsonRpcErrorCodes.resourceNotFound));
      expect(err.message, equals('Unknown resource'));
      expect(err.data, equals({'uri': 'dartalyzer://unknown'}));
    });

    test(
      'maps IndexNotFoundException to -32010 with MCP reconcile guidance',
      () {
        final err = McpErrorMapper.toJsonRpcError(
          IndexNotFoundException(
            path: '/tmp/proj',
            cause: StateError('secret internal cause'),
          ),
        );

        expect(err.code, equals(JsonRpcErrorCodes.indexNotFound));
        expect(err.message, contains('dartalyzer_reconcile'));
        expect(err.message, isNot(contains('buildIndex()')));
        expect(err.data?['error_type'], equals('IndexNotFoundException'));
        expect(err.data?['path'], equals('/tmp/proj'));
        expect(err.data?['hint'], contains('dartalyzer_reconcile'));
        expect(err.data?.containsKey('cause'), isFalse);
      },
    );

    test(
      'exhaustively maps all 12 DartalyzerException subtypes without cause leak',
      () {
        final cases = <(DartalyzerException, int)>[
          (IndexNotFoundException(path: '/p'), JsonRpcErrorCodes.indexNotFound),
          (IndexLockedException(path: '/p'), JsonRpcErrorCodes.indexLocked),
          (IndexCorruptException(path: '/p'), JsonRpcErrorCodes.indexCorrupt),
          (
            IndexQueryException(path: '/p', message: 'bad fts', cause: 'sql'),
            JsonRpcErrorCodes.indexQueryFailed,
          ),
          (ProjectNotFound(path: '/p'), JsonRpcErrorCodes.projectError),
          (InvalidPubspec(path: '/p'), JsonRpcErrorCodes.projectError),
          (UnsupportedProject(path: '/p'), JsonRpcErrorCodes.projectError),
          (
            PackageConfigurationInvalid(path: '/p'),
            JsonRpcErrorCodes.projectError,
          ),
          (
            WorkspaceResolutionFailure(path: '/p'),
            JsonRpcErrorCodes.projectError,
          ),
          (
            InvalidConfigurationException(path: '/p', message: 'bad cfg'),
            JsonRpcErrorCodes.projectError,
          ),
          (
            CoordinatorException(path: '/p', message: 'closed'),
            JsonRpcErrorCodes.coordinatorError,
          ),
          (
            FilesystemAccessFailure(path: '/p'),
            JsonRpcErrorCodes.coordinatorError,
          ),
        ];

        expect(cases.length, equals(12));
        for (final (ex, expectedCode) in cases) {
          final err = McpErrorMapper.toJsonRpcError(ex);
          expect(err.code, equals(expectedCode), reason: '${ex.runtimeType}');
          expect(err.data?['error_type'], equals('${ex.runtimeType}'));
          expect(err.data?['path'], equals('/p'));
          expect(err.data?.containsKey('cause'), isFalse);
        }
      },
    );

    test(
      'sanitizes unexpected errors to -32603 and logs details via package:logging',
      () {
        final records = <LogRecord>[];
        final sub = Logger(
          'dartalyzer.mcp.errors',
        ).onRecord.listen(records.add);
        addTearDown(sub.cancel);

        final trace = StackTrace.fromString(
          '#0 secretFunction (internal.dart:9)',
        );
        final err = McpErrorMapper.toJsonRpcError(
          StateError('internal sqlite path /secret/db'),
          trace,
        );

        expect(err.code, equals(JsonRpcErrorCodes.internalError));
        expect(err.message, equals('Internal server error.'));
        expect(err.data, isNull);
        expect(records, hasLength(1));
        expect(records.single.level, equals(Level.SEVERE));
        expect(
          records.single.error.toString(),
          contains('internal sqlite path'),
        );
        expect(
          records.single.stackTrace.toString(),
          contains('secretFunction'),
        );
      },
    );
  });
}
