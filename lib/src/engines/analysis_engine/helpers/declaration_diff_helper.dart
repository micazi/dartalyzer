import 'package:analyzer/dart/analysis/utilities.dart';

import '../models/dart_symbol_model.dart';
import '../models/symbol_id_model.dart';
import '../visitors/symbol_visitor.dart';
import 'symbol_id_resolver_helper.dart';

/// Semantic classification of differences between two versions of a Dart file.
enum SemanticChangeKind {
  /// Only private declarations, local variables, or method bodies changed.
  /// Dependent files do not need reanalysis.
  internalOnly,

  /// Public declaration signatures changed (added/removed class, modified public
  /// method signature, changed parameter names/types, altered return types,
  /// changed exports). Dependent files MUST be reanalyzed.
  publicApiChanged,

  /// File syntax or AST parse failed. Conservatively escalates.
  syntaxError,
}

/// The result of comparing old symbols vs new symbols in a file.
final class DeclarationDiffResult {
  final SemanticChangeKind changeKind;
  final List<SymbolId> affectedPublicSymbolIds;
  final String diffSummary;

  const DeclarationDiffResult({
    required this.changeKind,
    this.affectedPublicSymbolIds = const [],
    required this.diffSummary,
  });

  bool get requiresDependentReanalysis =>
      changeKind == SemanticChangeKind.publicApiChanged ||
      changeKind == SemanticChangeKind.syntaxError;

  @override
  String toString() =>
      'DeclarationDiffResult($changeKind, affectedPublic: ${affectedPublicSymbolIds.length}, summary: "$diffSummary")';
}

/// Helper in Engine 2 that evaluates semantic changes between declarations.
abstract final class DeclarationDiffHelper {
  /// Compares [oldSymbols] (e.g. retrieved from SQLite index) against [newSymbols]
  /// (extracted from newly parsed AST) for a specific file.
  static DeclarationDiffResult diff({
    required List<DartalyzerSymbol> oldSymbols,
    required List<DartalyzerSymbol> newSymbols,
    bool hadSyntaxErrors = false,
  }) {
    if (hadSyntaxErrors) {
      return const DeclarationDiffResult(
        changeKind: SemanticChangeKind.syntaxError,
        diffSummary:
            'Syntax errors detected during analysis; escalating conservatively',
      );
    }

    final oldMap = {for (final s in oldSymbols) s.id.canonicalValue: s};
    final newMap = {for (final s in newSymbols) s.id.canonicalValue: s};

    final affectedPublicIds = <SymbolId>[];
    final changeNotes = <String>[];

    // Check for removed symbols
    for (final oldSymbol in oldSymbols) {
      if (!newMap.containsKey(oldSymbol.id.canonicalValue)) {
        if (oldSymbol.isPublic) {
          affectedPublicIds.add(oldSymbol.id);
          changeNotes.add('Removed public symbol: ${oldSymbol.name}');
        }
      }
    }

    // Check for added symbols
    for (final newSymbol in newSymbols) {
      if (!oldMap.containsKey(newSymbol.id.canonicalValue)) {
        if (newSymbol.isPublic) {
          affectedPublicIds.add(newSymbol.id);
          changeNotes.add('Added public symbol: ${newSymbol.name}');
        }
      }
    }

    // Check for modified symbols (present in both)
    for (final entry in oldMap.entries) {
      final oldSym = entry.value;
      final newSym = newMap[entry.key];
      if (newSym == null) continue;

      if (!oldSym.isPublic && !newSym.isPublic) {
        // Both are private; internal change only
        continue;
      }

      // Check if visibility changed
      if (oldSym.isPublic != newSym.isPublic) {
        affectedPublicIds.add(newSym.id);
        changeNotes.add('Visibility changed for ${newSym.name}');
        continue;
      }

      // If both are public, inspect signature details
      if (_hasSignatureChanged(oldSym, newSym)) {
        affectedPublicIds.add(newSym.id);
        changeNotes.add('Signature modified for public symbol: ${newSym.name}');
      }
    }

    if (affectedPublicIds.isNotEmpty) {
      return DeclarationDiffResult(
        changeKind: SemanticChangeKind.publicApiChanged,
        affectedPublicSymbolIds: affectedPublicIds,
        diffSummary: changeNotes.join('; '),
      );
    }

    return const DeclarationDiffResult(
      changeKind: SemanticChangeKind.internalOnly,
      diffSummary:
          'Only private declarations or internal method bodies modified',
    );
  }

  /// Determines if public API surface of [a] and [b] differ.
  static bool _hasSignatureChanged(DartalyzerSymbol a, DartalyzerSymbol b) {
    if (a.kind != b.kind) return true;
    if (a.returnType != b.returnType) return true;
    if (a.isStatic != b.isStatic) return true;
    if (a.isAbstract != b.isAbstract) return true;
    if (a.isConst != b.isConst) return true;
    if (a.isFinal != b.isFinal) return true;

    // Compare parameters
    if (a.parameters.length != b.parameters.length) return true;
    for (var i = 0; i < a.parameters.length; i++) {
      if (a.parameters[i] != b.parameters[i]) return true;
    }

    // Compare type parameters
    if (a.typeParameters.length != b.typeParameters.length) return true;
    for (var i = 0; i < a.typeParameters.length; i++) {
      if (a.typeParameters[i] != b.typeParameters[i]) return true;
    }

    // Compare normalized type signature
    if (a.typeSignature != b.typeSignature) return true;

    return false;
  }

  /// Extracts syntactic symbols from a Dart source string without running type resolution.
  static List<DartalyzerSymbol> extractSyntacticSymbols({
    required String content,
    required String filePath,
    required String projectName,
  }) {
    final parseResult = parseString(
      content: content,
      path: filePath,
      throwIfDiagnostics: false,
    );
    final visitor = SymbolVisitor(
      projectName: projectName,
      relativePath: filePath,
      lineInfo: parseResult.lineInfo,
      resolver: SymbolIdResolver(projectName: projectName, projectRoot: ''),
    );
    parseResult.unit.accept(visitor);
    return visitor.symbols;
  }

  /// Quickly diffs old symbols against newly parsed file content without semantic resolution.
  static DeclarationDiffResult diffContent({
    required List<DartalyzerSymbol> oldSymbols,
    required String newContent,
    required String filePath,
    required String projectName,
  }) {
    try {
      final newSymbols = extractSyntacticSymbols(
        content: newContent,
        filePath: filePath,
        projectName: projectName,
      );
      return diff(oldSymbols: oldSymbols, newSymbols: newSymbols);
    } catch (e) {
      return const DeclarationDiffResult(
        changeKind: SemanticChangeKind.syntaxError,
        diffSummary:
            'Syntax or parse error encountered during fast syntactic diff',
      );
    }
  }
}
