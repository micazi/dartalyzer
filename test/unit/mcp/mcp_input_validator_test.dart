import 'package:dartalyzer/src/mcp/validation/mcp_input_validator.dart';
import 'package:test/test.dart';

void main() {
  group('McpInputValidator', () {
    test('requireObject accepts Map and rejects non-object values', () {
      expect(McpInputValidator.requireObject({'a': 1}), equals({'a': 1}));

      for (final bad in [null, 'str', 42, true, <Object>[]]) {
        expect(
          () => McpInputValidator.requireObject(bad, field: 'arguments'),
          throwsA(
            isA<McpValidationException>().having(
              (e) => e.field,
              'field',
              'arguments',
            ),
          ),
        );
      }
    });

    test('requireString enforces presence, non-empty, and maxLength', () {
      expect(McpInputValidator.requireString({'q': 'hello'}, 'q'), 'hello');
      expect(
        McpInputValidator.requireString({'q': '   '}, 'q', allowEmpty: true),
        '   ',
      );

      for (final args in [
        <String, dynamic>{},
        {'q': null},
        {'q': 123},
        {'q': '   '},
      ]) {
        expect(
          () => McpInputValidator.requireString(args, 'q'),
          throwsA(
            isA<McpValidationException>().having((e) => e.field, 'field', 'q'),
          ),
        );
      }

      expect(
        () =>
            McpInputValidator.requireString({'q': 'abcdef'}, 'q', maxLength: 3),
        throwsA(isA<McpValidationException>()),
      );
    });

    test('optionalString handles null, empty, and maxLength', () {
      expect(McpInputValidator.optionalString({}, 'name'), isNull);
      expect(McpInputValidator.optionalString({'name': null}, 'name'), isNull);
      expect(
        McpInputValidator.optionalString({'name': 'Foo'}, 'name'),
        equals('Foo'),
      );
      expect(
        () => McpInputValidator.optionalString({'name': ''}, 'name'),
        throwsA(isA<McpValidationException>()),
      );
      expect(
        () => McpInputValidator.optionalString({'name': 5}, 'name'),
        throwsA(isA<McpValidationException>()),
      );
    });

    test('optionalInt enforces strict int and bounds', () {
      expect(
        McpInputValidator.optionalInt({}, 'limit', defaultValue: 20),
        equals(20),
      );
      expect(
        McpInputValidator.optionalInt({'limit': 10}, 'limit', min: 1, max: 100),
        equals(10),
      );

      for (final bad in [10.0, 10.5, '10', true]) {
        expect(
          () => McpInputValidator.optionalInt({'limit': bad}, 'limit'),
          throwsA(
            isA<McpValidationException>().having(
              (e) => e.field,
              'field',
              'limit',
            ),
          ),
        );
      }

      expect(
        () => McpInputValidator.optionalInt({'limit': 0}, 'limit', min: 1),
        throwsA(isA<McpValidationException>()),
      );
      expect(
        () => McpInputValidator.optionalInt({'limit': 101}, 'limit', max: 100),
        throwsA(isA<McpValidationException>()),
      );
    });

    test('optionalBool enforces strict bool', () {
      expect(
        McpInputValidator.optionalBool({}, 'force', defaultValue: false),
        isFalse,
      );
      expect(McpInputValidator.optionalBool({'force': true}, 'force'), isTrue);
      expect(
        () => McpInputValidator.optionalBool({'force': 'true'}, 'force'),
        throwsA(isA<McpValidationException>()),
      );
    });

    test(
      'optionalStringList validates list type, element types, and maxItems',
      () {
        expect(McpInputValidator.optionalStringList({}, 'paths'), isNull);
        expect(
          McpInputValidator.optionalStringList({
            'paths': ['a.dart', 'b.dart'],
          }, 'paths'),
          equals(['a.dart', 'b.dart']),
        );

        for (final bad in [
          'a.dart',
          [123],
          ['a.dart', '  '],
          ['a', 'b', 'c'],
        ]) {
          expect(
            () => McpInputValidator.optionalStringList(
              {'paths': bad},
              'paths',
              maxItems: 2,
            ),
            throwsA(
              isA<McpValidationException>().having(
                (e) => e.field,
                'field',
                'paths',
              ),
            ),
          );
        }
      },
    );

    test('optionalEnum maps allowed keys and rejects invalid values', () {
      const severities = {'error': 1, 'warning': 2};
      expect(
        McpInputValidator.optionalEnum({}, 'severity', severities),
        isNull,
      );
      expect(
        McpInputValidator.optionalEnum(
          {'severity': 'error'},
          'severity',
          severities,
        ),
        equals(1),
      );
      expect(
        () => McpInputValidator.optionalEnum(
          {'severity': 'critical'},
          'severity',
          severities,
        ),
        throwsA(
          isA<McpValidationException>().having(
            (e) => e.field,
            'field',
            'severity',
          ),
        ),
      );
    });

    test('rejectUnknownKeys fails with field set to unexpected key', () {
      McpInputValidator.rejectUnknownKeys({'query': 'foo'}, {'query', 'limit'});

      expect(
        () => McpInputValidator.rejectUnknownKeys(
          {'query': 'foo', 'extra': true},
          {'query', 'limit'},
        ),
        throwsA(
          isA<McpValidationException>().having(
            (e) => e.field,
            'field',
            'extra',
          ),
        ),
      );
    });
  });
}
