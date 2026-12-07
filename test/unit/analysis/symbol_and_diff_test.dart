import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/helpers/declaration_diff_helper.dart';
import 'package:test/test.dart';

void main() {
  group('SymbolId & SourceSpan', () {
    test(
      'parses package: and dart: SymbolIds and supports equality/sorting',
      () {
        final pkgId = SymbolId.parse('package:my_pkg/lib/auth.dart#Auth.login');
        expect(pkgId.packageName, equals('my_pkg'));
        expect(pkgId.filePath, equals('lib/auth.dart'));
        expect(pkgId.qualifiedName, equals('Auth.login'));
        expect(
          pkgId.canonicalValue,
          equals('package:my_pkg/lib/auth.dart#Auth.login'),
        );

        final dartId = SymbolId.parse('dart:core#String');
        expect(dartId.packageName, equals('dart'));
        expect(dartId.filePath, equals('core'));
        expect(dartId.qualifiedName, equals('String'));
        expect(dartId.canonicalValue, equals('dart:core#String'));

        const rawId = SymbolId.raw('package:my_pkg/lib/auth.dart#Auth.login');
        expect(rawId, equals(pkgId));
        expect(rawId.hashCode, equals(pkgId.hashCode));
        expect(dartId.compareTo(pkgId), lessThan(0));
      },
    );

    test('SymbolId.parse rejects malformed strings', () {
      expect(() => SymbolId.parse('no_scheme#Foo'), throwsFormatException);
      expect(() => SymbolId.parse('dart:core'), throwsFormatException);
      expect(
        () => SymbolId.parse('package:pkg/file.dart'),
        throwsFormatException,
      );
      expect(
        () => SymbolId.parse('package:pkg_only#Foo'),
        throwsFormatException,
      );
    });

    test('SourceSpan serializes toJson and formats toString', () {
      const span = SourceSpan(
        filePath: 'lib/a.dart',
        startLine: 10,
        startColumn: 3,
        endLine: 15,
        endColumn: 4,
        offset: 100,
        length: 50,
      );
      expect(span.toJson()['start_line'], equals(10));
      expect(span.toJson()['end_column'], equals(4));
      expect(span.toString(), contains('lib/a.dart:10:3'));
    });
  });

  group('DeclarationDiffHelper', () {
    test(
      'detects internal-only edits vs public API additions/removals/changes',
      () {
        const oldSource = '''
class Greeter {
  final String prefix;
  const Greeter(this.prefix);
  String greet(String name) {
    return '\$prefix \$name';
  }
  void _helper() {}
}
''';
        final oldSymbols = DeclarationDiffHelper.extractSyntacticSymbols(
          content: oldSource,
          filePath: 'lib/greeter.dart',
          projectName: 'demo',
        );

        // 1. Body-only & private helper change -> internalOnly
        const bodyEditSource = '''
class Greeter {
  final String prefix;
  const Greeter(this.prefix);
  String greet(String name) {
    final msg = '\$prefix, \$name!';
    return msg;
  }
  void _helper() {
    print('changed');
  }
}
''';
        final internalResult = DeclarationDiffHelper.diffContent(
          oldSymbols: oldSymbols,
          newContent: bodyEditSource,
          filePath: 'lib/greeter.dart',
          projectName: 'demo',
        );
        expect(
          internalResult.changeKind,
          equals(SemanticChangeKind.internalOnly),
        );
        expect(internalResult.requiresDependentReanalysis, isFalse);

        // 2. Public parameter type change -> publicApiChanged
        const signatureEditSource = '''
class Greeter {
  final String prefix;
  const Greeter(this.prefix);
  String greet(int count) => '\$prefix \$count';
  void _helper() {}
}
''';
        final sigResult = DeclarationDiffHelper.diffContent(
          oldSymbols: oldSymbols,
          newContent: signatureEditSource,
          filePath: 'lib/greeter.dart',
          projectName: 'demo',
        );
        expect(
          sigResult.changeKind,
          equals(SemanticChangeKind.publicApiChanged),
        );
        expect(sigResult.requiresDependentReanalysis, isTrue);
        expect(sigResult.affectedPublicSymbolIds, isNotEmpty);

        // 3. Added public class -> publicApiChanged
        const addedClassSource =
            '''
$oldSource
class ExtraService {}
''';
        final addedResult = DeclarationDiffHelper.diffContent(
          oldSymbols: oldSymbols,
          newContent: addedClassSource,
          filePath: 'lib/greeter.dart',
          projectName: 'demo',
        );
        expect(
          addedResult.changeKind,
          equals(SemanticChangeKind.publicApiChanged),
        );

        // 4. Syntax error flag -> syntaxError
        final syntaxResult = DeclarationDiffHelper.diff(
          oldSymbols: oldSymbols,
          newSymbols: const [],
          hadSyntaxErrors: true,
        );
        expect(syntaxResult.changeKind, equals(SemanticChangeKind.syntaxError));
        expect(syntaxResult.requiresDependentReanalysis, isTrue);
      },
    );
  });

  group('Enums & DiagnosticReport', () {
    test(
      'SymbolKind, RelationshipKind, and DiagnosticSeverity labels work',
      () {
        expect(SymbolKind.extensionType_.label, equals('extension_type'));
        expect(RelationshipKind.extends_.label, equals('extends'));
        expect(DiagnosticSeverity.error.name, equals('error'));
      },
    );
  });
}
