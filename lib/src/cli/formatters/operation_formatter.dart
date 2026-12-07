import 'package:darted_cli/console_helper.dart';

import '../../coordinator/documentation/documentation_service.dart';
import '../../coordinator/events/reactive_events.dart';
import '../../coordinator/index_result.dart';
import '../../engines/shared/enums/processing_status_enum.dart';

/// Formats operational results (index, docs, watch) into color-coded console output.
abstract final class OperationFormatter {
  /// Formats an [IndexResult] into a styled summary string.
  static String formatIndex(IndexResult result, {bool verbose = false}) {
    final buffer = StringBuffer();
    final headerColor = result.isSuccess
        ? ConsoleColor.green
        : ConsoleColor.red;
    final title = result.isSuccess
        ? 'Index Completed Successfully'
        : 'Index Operation Failed';
    buffer.writeln('=== $title ==='.withColor(headerColor));
    buffer.writeln(
      '  Operation: ${result.operationKind.name}'.withColor(ConsoleColor.white),
    );
    buffer.writeln('  Freshness: ${result.freshness.name}');
    buffer.writeln(
      '  Status: ${result.status.name}'.withColor(
        result.status == ProcessingStatus.ready
            ? ConsoleColor.green
            : ConsoleColor.yellow,
      ),
    );
    buffer.writeln('  Duration: ${result.elapsed.inMilliseconds}ms');
    buffer.writeln('  Generation: ${result.metadata.generationId}');
    buffer.writeln('  Completeness: ${result.metadata.completeness.name}');
    buffer.writeln('  File Changes:');
    buffer.writeln('    - Updated: ${result.updatedFiles.length} file(s)');
    buffer.writeln('    - Deleted: ${result.deletedFiles.length} file(s)');

    if (result.metadata.unanalyzedFiles.isNotEmpty) {
      buffer.writeln(
        '  Unanalyzed Files: ${result.metadata.unanalyzedFiles.length}'
            .withColor(ConsoleColor.yellow),
      );
    }

    if (result.errorMessage != null) {
      buffer.writeln(
        '  Error: ${result.errorMessage}'.withColor(ConsoleColor.red),
      );
    }

    if (verbose &&
        (result.updatedFiles.isNotEmpty || result.deletedFiles.isNotEmpty)) {
      buffer.writeln('\n  Details:');
      for (final f in result.updatedFiles) {
        buffer.writeln('    + $f'.withColor(ConsoleColor.green));
      }
      for (final f in result.deletedFiles) {
        buffer.writeln('    - $f'.withColor(ConsoleColor.red));
      }
    }
    return buffer.toString().trimRight();
  }

  /// Formats a [DocumentationResult] into a styled summary string.
  static String formatDocs(DocumentationResult result) {
    final buffer = StringBuffer();
    buffer.writeln(
      '=== Documentation Generated ==='.withColor(ConsoleColor.green),
    );
    buffer.writeln(
      '  Output Directory: ${result.outputDirectory}'.withColor(
        ConsoleColor.white,
      ),
    );
    buffer.writeln('  Duration: ${result.elapsed.inMilliseconds}ms');
    buffer.writeln('  Generated Documents:');
    for (final doc in result.writtenFiles) {
      buffer.writeln('    - $doc'.withColor(ConsoleColor.cyan));
    }
    return buffer.toString().trimRight();
  }

  /// Formats a [ReactiveEvent] into a single-line styled notification.
  static String formatEvent(ReactiveEvent event) {
    return switch (event) {
      FileChangeDetectedEvent e =>
        '⚡ [File Change] ${e.paths.length} file(s) changed: ${e.paths.join(', ')}'
            .withColor(ConsoleColor.yellow),
      ReconciliationStartedEvent _ =>
        '↻ [Reconciling] Starting authoritative index reconciliation...'
            .withColor(ConsoleColor.cyan),
      IndexCommittedEvent e =>
        '✓ [Committed] Generation ${e.generationId.length >= 8 ? e.generationId.substring(0, 8) : e.generationId} (${e.updatedFiles.length} updated, ${e.deletedFiles.length} removed) in ${e.elapsed.inMilliseconds}ms'
            .withColor(ConsoleColor.green),
      ReconciliationFailedEvent e =>
        '✗ [Reconciliation Error] ${e.error} (${e.elapsed.inMilliseconds}ms)'
            .withColor(ConsoleColor.red),
    };
  }
}
