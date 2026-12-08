import 'package:darted_cli/console_helper.dart';

import '../../../coordinator/dartalyzer_coordinator.dart';
import '../../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../../engines/analysis_engine/models/symbol_id_model.dart';
import '../../../engines/index_engine/contracts/dartalyzer_index_contract.dart';
import '../../../engines/shared/models/dartalyzer_exception_model.dart';
import '../../formatters/query_formatter.dart';

/// Shared helper functions and resolution utilities for query subcommands.
abstract final class QueryHelper {
  /// Opens the index for [targetPath] and executes [action], safely catching
  /// [IndexNotFoundException] and formatting the appropriate error response.
  static Future<void> executeIndexQuery({
    required String targetPath,
    required bool isJson,
    required Future<void> Function(
      DartalyzerCoordinator coordinator,
      DartalyzerIndex index,
    )
    action,
  }) async {
    DartalyzerCoordinator? coordinator;
    try {
      coordinator = await DartalyzerCoordinator.open(targetPath);
      final index = await coordinator.openIndex();
      try {
        await action(coordinator, index);
      } finally {
        await index.close();
      }
    } on IndexNotFoundException {
      final msg = QueryFormatter.formatIndexMissing(
        path: targetPath,
        isJson: isJson,
      );
      ConsoleHelper.write(msg);
    } on ProjectNotFound catch (e) {
      if (isJson) {
        ConsoleHelper.write(
          QueryFormatter.formatIndexMissing(path: targetPath, isJson: true),
        );
      } else {
        ConsoleHelper.write(
          'Project not found: ${e.message}\n  path: ${e.path}'.withColor(
            ConsoleColor.red,
          ),
        );
      }
    } catch (e) {
      if (isJson) {
        ConsoleHelper.write(
          QueryFormatter.formatIndexMissing(path: targetPath, isJson: true),
        );
      } else {
        ConsoleHelper.write('Query failed: $e'.withColor(ConsoleColor.red));
      }
      rethrow;
    } finally {
      if (coordinator != null && !coordinator.isClosed) {
        await coordinator.close();
      }
    }
  }

  /// Resolves an input query string into a list of [SymbolId]s.
  ///
  /// If [input] starts with `package:` or `dart:`, attempts direct parse.
  /// Otherwise, searches by declaration name using [index.findByName].
  static Future<List<SymbolId>> resolveSymbolIds(
    DartalyzerIndex index,
    String input,
  ) async {
    final trimmed = input.trim();
    if (trimmed.startsWith('package:') || trimmed.startsWith('dart:')) {
      try {
        final parsed = SymbolId.parse(trimmed);
        final direct = await index.getSymbol(parsed);
        if (direct != null) {
          return [direct.id];
        }
      } catch (_) {
        // Fall back to raw or name search if parse fails
      }
      return [SymbolId.raw(trimmed)];
    }

    if (trimmed.contains('.')) {
      final byQualified = await index.findByQualifiedName(trimmed);
      if (byQualified.isNotEmpty) {
        return byQualified.map((s) => s.id).toList();
      }
    }

    final byName = await index.findByName(trimmed);
    if (byName.isNotEmpty) {
      return byName.map((s) => s.id).toList();
    }

    // Try finding by query if exact match returned nothing
    final fts = await index.searchLexical(trimmed, limit: 5);
    if (fts.isNotEmpty) {
      return fts.map((s) => s.symbol.id).toList();
    }

    return [SymbolId.raw(trimmed)];
  }

  /// Looks up symbol declarations either by canonical ID or simple name.
  static Future<List<DartalyzerSymbol>> resolveSymbols(
    DartalyzerIndex index,
    String input,
  ) async {
    final trimmed = input.trim();
    if (trimmed.startsWith('package:') || trimmed.startsWith('dart:')) {
      try {
        final parsed = SymbolId.parse(trimmed);
        final direct = await index.getSymbol(parsed);
        if (direct != null) {
          return [direct];
        }
      } catch (_) {}
    }

    if (trimmed.contains('.')) {
      final byQualified = await index.findByQualifiedName(trimmed);
      if (byQualified.isNotEmpty) {
        return byQualified;
      }
    }

    final byName = await index.findByName(trimmed);
    if (byName.isNotEmpty) {
      return byName;
    }

    // Fall back to lexical search match
    final searchHits = await index.searchLexical(trimmed, limit: 10);
    return searchHits.map((h) => h.symbol).toList();
  }
}
