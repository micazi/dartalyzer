import 'package:dartalyzer/src/mcp/protocol/json_rpc_models.dart';
import 'package:test/test.dart';

void main() {
  group('JsonRpcParser', () {
    test('parses valid request with string id and object params', () {
      final result = JsonRpcParser.parseLine(
        '{"jsonrpc":"2.0","id":"req-1","method":"tools/list","params":{"cursor":"abc"}}',
      );

      expect(result, isA<JsonRpcParseSuccess>());
      final msg = (result as JsonRpcParseSuccess).message;
      expect(msg, isA<JsonRpcRequest>());
      final req = msg as JsonRpcRequest;
      expect(req.id, equals('req-1'));
      expect(req.method, equals('tools/list'));
      expect(req.params, equals({'cursor': 'abc'}));
    });

    test('parses valid request with integer id and omitted params', () {
      final result = JsonRpcParser.parseLine(
        '{"jsonrpc":"2.0","id":42,"method":"ping"}',
      );

      expect(result, isA<JsonRpcParseSuccess>());
      final req = (result as JsonRpcParseSuccess).message as JsonRpcRequest;
      expect(req.id, equals(42));
      expect(req.method, equals('ping'));
      expect(req.params, isEmpty);
    });

    test('normalizes explicit null params to empty map', () {
      final result = JsonRpcParser.parseLine(
        '{"jsonrpc":"2.0","id":1,"method":"ping","params":null}',
      );

      expect(result, isA<JsonRpcParseSuccess>());
      final req = (result as JsonRpcParseSuccess).message as JsonRpcRequest;
      expect(req.params, isEmpty);
    });

    test('parses valid notification without id', () {
      final result = JsonRpcParser.parseLine(
        '{"jsonrpc":"2.0","method":"notifications/initialized"}',
      );

      expect(result, isA<JsonRpcParseSuccess>());
      final msg = (result as JsonRpcParseSuccess).message;
      expect(msg, isA<JsonRpcNotification>());
      expect(msg.method, equals('notifications/initialized'));
      expect(msg.params, isEmpty);
    });

    test('rejects malformed JSON with -32700 parseError and null id', () {
      final result = JsonRpcParser.parseLine('{not valid json');

      expect(result, isA<JsonRpcParseFailure>());
      final failure = result as JsonRpcParseFailure;
      expect(failure.code, equals(JsonRpcErrorCodes.parseError));
      expect(failure.id, isNull);
      expect(failure.suppressResponse, isFalse);
    });

    test('rejects JSON batch arrays with -32600 invalidRequest', () {
      final result = JsonRpcParser.parseLine(
        '[{"jsonrpc":"2.0","id":1,"method":"ping"}]',
      );

      expect(result, isA<JsonRpcParseFailure>());
      final failure = result as JsonRpcParseFailure;
      expect(failure.code, equals(JsonRpcErrorCodes.invalidRequest));
      expect(failure.id, isNull);
      expect(failure.suppressResponse, isFalse);
    });

    test('rejects non-object JSON primitives with -32600 invalidRequest', () {
      for (final raw in ['123', '"hello"', 'true', 'null']) {
        final result = JsonRpcParser.parseLine(raw);
        expect(result, isA<JsonRpcParseFailure>(), reason: 'input: $raw');
        final failure = result as JsonRpcParseFailure;
        expect(failure.code, equals(JsonRpcErrorCodes.invalidRequest));
        expect(failure.id, isNull);
        expect(failure.suppressResponse, isFalse);
      }
    });

    test('rejects invalid id types with -32600 and null id', () {
      for (final rawId in ['null', 'true', '1.5', '[1]', '{"a":1}']) {
        final result = JsonRpcParser.parseLine(
          '{"jsonrpc":"2.0","id":$rawId,"method":"ping"}',
        );
        expect(result, isA<JsonRpcParseFailure>(), reason: 'id: $rawId');
        final failure = result as JsonRpcParseFailure;
        expect(failure.code, equals(JsonRpcErrorCodes.invalidRequest));
        expect(failure.id, isNull);
        expect(failure.suppressResponse, isFalse);
      }
    });

    test('echoes valid id when jsonrpc version or method is invalid', () {
      final badVersion = JsonRpcParser.parseLine(
        '{"jsonrpc":"1.0","id":7,"method":"ping"}',
      );
      expect(badVersion, isA<JsonRpcParseFailure>());
      final f1 = badVersion as JsonRpcParseFailure;
      expect(f1.code, equals(JsonRpcErrorCodes.invalidRequest));
      expect(f1.id, equals(7));
      expect(f1.suppressResponse, isFalse);

      final emptyMethod = JsonRpcParser.parseLine(
        '{"jsonrpc":"2.0","id":"abc","method":"   "}',
      );
      expect(emptyMethod, isA<JsonRpcParseFailure>());
      final f2 = emptyMethod as JsonRpcParseFailure;
      expect(f2.code, equals(JsonRpcErrorCodes.invalidRequest));
      expect(f2.id, equals('abc'));
      expect(f2.suppressResponse, isFalse);
    });

    test('rejects non-object params on request with -32602 and echoes id', () {
      final result = JsonRpcParser.parseLine(
        '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":[1,2]}',
      );

      expect(result, isA<JsonRpcParseFailure>());
      final failure = result as JsonRpcParseFailure;
      expect(failure.code, equals(JsonRpcErrorCodes.invalidParams));
      expect(failure.id, equals(9));
      expect(failure.suppressResponse, isFalse);
    });

    test('suppresses response when notification fails params validation', () {
      final result = JsonRpcParser.parseLine(
        '{"jsonrpc":"2.0","method":"notifications/cancelled","params":"bad"}',
      );

      expect(result, isA<JsonRpcParseFailure>());
      final failure = result as JsonRpcParseFailure;
      expect(failure.code, equals(JsonRpcErrorCodes.invalidParams));
      expect(failure.id, isNull);
      expect(failure.suppressResponse, isTrue);
    });
  });

  group('JsonRpcResponse', () {
    test('serializes success and failure envelopes with id', () {
      final ok = JsonRpcResponse.success(id: 1, result: {'ok': true});
      expect(
        ok.toJson(),
        equals({
          'jsonrpc': '2.0',
          'id': 1,
          'result': {'ok': true},
        }),
      );

      final err = JsonRpcResponse.failure(
        id: null,
        error: const JsonRpcError(
          code: JsonRpcErrorCodes.parseError,
          message: 'Parse error',
        ),
      );
      expect(
        err.toJson(),
        equals({
          'jsonrpc': '2.0',
          'id': null,
          'error': {'code': -32700, 'message': 'Parse error'},
        }),
      );
    });
  });
}
