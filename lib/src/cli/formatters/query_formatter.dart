import 'dart:convert';

import 'package:darted_cli/console_helper.dart';

import '../../engines/analysis_engine/enums/diagnostic_severity_enum.dart';
import '../../engines/analysis_engine/models/dart_diagnostic_model.dart';
import '../../engines/analysis_engine/models/dart_relationship_model.dart';
import '../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../engines/index_engine/contracts/dartalyzer_index_contract.dart';

/// Formats code intelligence query results into terminal-styled text or JSON.
abstract final class QueryFormatter {
  /// Formats lexical search results.
  static String formatSearchResults(
    List<SymbolSearchResult> results, {
    bool isJson = false,
  }) {
    if (isJson) {
      final list = results
          .map(
            (r) => {
              'symbol': r.symbol.toJson(),
              if (r.matchSnippet != null) 'match_snippet': r.matchSnippet,
              'rank': r.rank,
            },
          )
          .toList();
      return jsonEncode(list);
    }

    final buffer = StringBuffer();
    buffer.writeln(
      '=== Search Results (${results.length}) ==='.withColor(ConsoleColor.cyan),
    );
    if (results.isEmpty) {
      buffer.writeln(
        '  No matching symbols found.'.withColor(ConsoleColor.grey),
      );
      return buffer.toString().trimRight();
    }

    for (var i = 0; i < results.length; i++) {
      final hit = results[i];
      final sym = hit.symbol;
      buffer.writeln(
        '  ${i + 1}. ${sym.name} (${sym.kind.name})'.withColor(
          ConsoleColor.white,
        ),
      );
      buffer.writeln(
        '     ID: ${sym.id.canonicalValue}'.withColor(ConsoleColor.grey),
      );
      buffer.writeln('     Location: ${sym.location}');
      buffer.writeln('     Score: ${hit.rank.toStringAsFixed(3)}');
      if (hit.matchSnippet != null && hit.matchSnippet!.trim().isNotEmpty) {
        buffer.writeln(
          '     Snippet: ${hit.matchSnippet!.trim()}'.withColor(
            ConsoleColor.yellow,
          ),
        );
      }
    }
    return buffer.toString().trimRight();
  }

  /// Formats symbol declaration lookups.
  static String formatSymbols(
    List<DartalyzerSymbol> symbols, {
    bool isJson = false,
  }) {
    if (isJson) {
      final list = symbols.map((s) => s.toJson()).toList();
      return jsonEncode(list);
    }

    final buffer = StringBuffer();
    buffer.writeln(
      '=== Symbol Declarations (${symbols.length}) ==='.withColor(
        ConsoleColor.cyan,
      ),
    );
    if (symbols.isEmpty) {
      buffer.writeln(
        '  No symbols found matching the query.'.withColor(ConsoleColor.grey),
      );
      return buffer.toString().trimRight();
    }

    for (var i = 0; i < symbols.length; i++) {
      final sym = symbols[i];
      buffer.writeln(
        '  ${i + 1}. ${sym.name} [${sym.kind.name}]'.withColor(
          ConsoleColor.white,
        ),
      );
      buffer.writeln(
        '     ID: ${sym.id.canonicalValue}'.withColor(ConsoleColor.grey),
      );
      buffer.writeln('     Location: ${sym.location}');
      if (sym.typeSignature != null && sym.typeSignature!.isNotEmpty) {
        buffer.writeln('     Signature: ${sym.typeSignature!}');
      }
      if (sym.parentId != null) {
        buffer.writeln(
          '     Parent: ${sym.parentId!.canonicalValue}'.withColor(
            ConsoleColor.grey,
          ),
        );
      }
      if (sym.docComment != null && sym.docComment!.trim().isNotEmpty) {
        buffer.writeln(
          '     Doc: ${sym.docComment!.trim()}'.withColor(ConsoleColor.green),
        );
      }
    }
    return buffer.toString().trimRight();
  }

  /// Formats caller query results.
  static String formatCallers({
    required String target,
    required List<DartalyzerSymbol> callers,
    required List<DartalyzerRelationship> callSites,
    bool isJson = false,
  }) {
    if (isJson) {
      return jsonEncode({
        'target': target,
        'callers': callers.map((c) => c.toJson()).toList(),
        'call_sites': callSites.map((cs) => cs.toJson()).toList(),
      });
    }

    final buffer = StringBuffer();
    buffer.writeln('=== Callers for: $target ==='.withColor(ConsoleColor.cyan));
    buffer.writeln('  Total Callers: ${callers.length}');
    buffer.writeln('  Total Call Sites: ${callSites.length}');

    if (callers.isEmpty && callSites.isEmpty) {
      buffer.writeln('  No callers found.'.withColor(ConsoleColor.grey));
      return buffer.toString().trimRight();
    }

    if (callers.isNotEmpty) {
      buffer.writeln('\n  Caller Declarations:'.withColor(ConsoleColor.white));
      for (final c in callers) {
        buffer.writeln(
          '    - ${c.name} (${c.kind.name}) in ${c.location.filePath}:${c.location.startLine}',
        );
        buffer.writeln(
          '      ${c.id.canonicalValue}'.withColor(ConsoleColor.grey),
        );
      }
    }

    if (callSites.isNotEmpty) {
      buffer.writeln('\n  Discrete Call Sites:'.withColor(ConsoleColor.white));
      for (final cs in callSites) {
        final loc = cs.location != null
            ? '${cs.location!.filePath}:${cs.location!.startLine}'
            : 'unknown location';
        buffer.writeln('    - from ${cs.fromId.canonicalValue} at $loc');
      }
    }

    return buffer.toString().trimRight();
  }

  /// Formats incoming reference query results.
  static String formatReferences({
    required String target,
    required List<String> resolvedTargetIds,
    required List<DartalyzerSymbol> referencers,
    required List<DartalyzerRelationship> references,
    bool isJson = false,
  }) {
    final countsByKind = <String, int>{};
    for (final r in references) {
      final label = r.kind.label;
      countsByKind[label] = (countsByKind[label] ?? 0) + 1;
    }
    final sortedCounts = Map<String, int>.fromEntries(
      countsByKind.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );

    if (isJson) {
      return jsonEncode({
        'target': target,
        'resolved_target_ids': resolvedTargetIds,
        'referencers': referencers.map((r) => r.toJson()).toList(),
        'references': references.map((r) => r.toJson()).toList(),
        'counts_by_kind': sortedCounts,
      });
    }

    final buffer = StringBuffer();
    buffer.writeln(
      '=== References for: $target ==='.withColor(ConsoleColor.cyan),
    );
    buffer.writeln('  Total Referencers: ${referencers.length}');
    buffer.writeln('  Total References: ${references.length}');

    if (sortedCounts.isNotEmpty) {
      final summary = sortedCounts.entries
          .map((e) => '${e.key}: ${e.value}')
          .join(', ');
      buffer.writeln('  Kinds: $summary');
    }

    if (referencers.isEmpty && references.isEmpty) {
      buffer.writeln('  No references found.'.withColor(ConsoleColor.grey));
      return buffer.toString().trimRight();
    }

    if (referencers.isNotEmpty) {
      buffer.writeln(
        '\n  Referencing Declarations:'.withColor(ConsoleColor.white),
      );
      for (final r in referencers) {
        buffer.writeln(
          '    - ${r.name} (${r.kind.name}) in ${r.location.filePath}:${r.location.startLine}',
        );
        buffer.writeln(
          '      ${r.id.canonicalValue}'.withColor(ConsoleColor.grey),
        );
      }
    }

    if (references.isNotEmpty) {
      buffer.writeln('\n  Reference Sites:'.withColor(ConsoleColor.white));
      for (final ref in references) {
        final loc = ref.location != null
            ? '${ref.location!.filePath}:${ref.location!.startLine}:${ref.location!.startColumn}'
            : 'unknown location';
        final desc = (ref.description != null && ref.description!.isNotEmpty)
            ? ' (${ref.description})'
            : '';
        buffer.writeln(
          '    - [${ref.kind.label}] from ${ref.fromId.canonicalValue} at $loc$desc',
        );
      }
    }

    return buffer.toString().trimRight();
  }

  /// Formats callee query results.
  static String formatCallees({
    required String caller,
    required List<DartalyzerSymbol> callees,
    bool isJson = false,
  }) {
    if (isJson) {
      return jsonEncode({
        'caller': caller,
        'callees': callees.map((c) => c.toJson()).toList(),
      });
    }

    final buffer = StringBuffer();
    buffer.writeln('=== Callees for: $caller ==='.withColor(ConsoleColor.cyan));
    buffer.writeln('  Total Callees: ${callees.length}');

    if (callees.isEmpty) {
      buffer.writeln('  No callees found.'.withColor(ConsoleColor.grey));
      return buffer.toString().trimRight();
    }

    for (final c in callees) {
      buffer.writeln(
        '    - ${c.name} (${c.kind.name}) in ${c.location.filePath}:${c.location.startLine}',
      );
      buffer.writeln(
        '      ${c.id.canonicalValue}'.withColor(ConsoleColor.grey),
      );
    }

    return buffer.toString().trimRight();
  }

  /// Formats inheritance and implementation hierarchy.
  static String formatHierarchy({
    required String symbol,
    DartalyzerSymbol? superclass,
    required List<DartalyzerSymbol> subclasses,
    required List<DartalyzerSymbol> implementations,
    bool isJson = false,
  }) {
    if (isJson) {
      return jsonEncode({
        'symbol': symbol,
        'superclass': superclass?.toJson(),
        'subclasses': subclasses.map((s) => s.toJson()).toList(),
        'implementations': implementations.map((i) => i.toJson()).toList(),
      });
    }

    final buffer = StringBuffer();
    buffer.writeln(
      '=== Type Hierarchy for: $symbol ==='.withColor(ConsoleColor.cyan),
    );

    buffer.writeln('  Superclass:'.withColor(ConsoleColor.white));
    if (superclass != null) {
      buffer.writeln(
        '    - ${superclass.name} (${superclass.id.canonicalValue})'.withColor(
          ConsoleColor.green,
        ),
      );
    } else {
      buffer.writeln('    - None'.withColor(ConsoleColor.grey));
    }

    buffer.writeln(
      '\n  Direct Subclasses (${subclasses.length}):'.withColor(
        ConsoleColor.white,
      ),
    );
    if (subclasses.isEmpty) {
      buffer.writeln('    - None'.withColor(ConsoleColor.grey));
    } else {
      for (final s in subclasses) {
        buffer.writeln(
          '    - ${s.name} (${s.id.canonicalValue})'.withColor(
            ConsoleColor.yellow,
          ),
        );
      }
    }

    buffer.writeln(
      '\n  Interface Implementations (${implementations.length}):'.withColor(
        ConsoleColor.white,
      ),
    );
    if (implementations.isEmpty) {
      buffer.writeln('    - None'.withColor(ConsoleColor.grey));
    } else {
      for (final imp in implementations) {
        buffer.writeln(
          '    - ${imp.name} (${imp.id.canonicalValue})'.withColor(
            ConsoleColor.magenta,
          ),
        );
      }
    }

    return buffer.toString().trimRight();
  }

  /// Formats compiler diagnostics.
  static String formatDiagnostics(
    List<DartalyzerDiagnostic> diagnostics, {
    bool isJson = false,
  }) {
    if (isJson) {
      final list = diagnostics.map((d) => d.toJson()).toList();
      return jsonEncode(list);
    }

    final buffer = StringBuffer();
    buffer.writeln(
      '=== Diagnostics (${diagnostics.length}) ==='.withColor(
        ConsoleColor.cyan,
      ),
    );
    if (diagnostics.isEmpty) {
      buffer.writeln('  No diagnostics found.'.withColor(ConsoleColor.green));
      return buffer.toString().trimRight();
    }

    for (final d in diagnostics) {
      final color = switch (d.severity) {
        DiagnosticSeverity.error => ConsoleColor.red,
        DiagnosticSeverity.warning => ConsoleColor.yellow,
        DiagnosticSeverity.info => ConsoleColor.cyan,
        DiagnosticSeverity.lint => ConsoleColor.magenta,
      };

      final codeStr = d.code.isNotEmpty ? ' [${d.code}]' : '';
      buffer.writeln(
        '  ${d.severity.name.toUpperCase()}$codeStr: ${d.message}'.withColor(
          color,
        ),
      );
      buffer.writeln('    at ${d.location}'.withColor(ConsoleColor.grey));
    }
    return buffer.toString().trimRight();
  }

  /// Formats index aggregate statistics.
  static String formatStats(IndexStatistics stats, {bool isJson = false}) {
    if (isJson) {
      return jsonEncode(stats.toJson());
    }

    final buffer = StringBuffer();
    buffer.writeln(
      '=== Persistent Index Statistics ==='.withColor(ConsoleColor.cyan),
    );
    buffer.writeln('  Files: ${stats.fileCount}');
    buffer.writeln('  Declarations: ${stats.symbolCount}');
    buffer.writeln('  Relationships: ${stats.relationshipCount}');
    buffer.writeln('  Diagnostics: ${stats.diagnosticCount}');
    return buffer.toString().trimRight();
  }

  /// Formats missing index error message.
  static String formatIndexMissing({
    required String path,
    bool isJson = false,
  }) {
    if (isJson) {
      return jsonEncode({
        'error':
            'Persistent index not found at $path. Run "dartalyzer index" to build.',
        'index_missing': true,
        'path': path,
      });
    }

    return 'Persistent index not found for: $path\n'
            'Please run "dartalyzer index" first to create the index.'
        .withColor(ConsoleColor.red);
  }
}
