import 'package:darted_cli/console_helper.dart';

import '../../engines/shared/enums/processing_status_enum.dart';
import '../../engines/shared/models/coordinator_status_model.dart';

/// Formats [DartalyzerStatus] into human-readable, color-coded console output.
abstract final class StatusFormatter {
  /// Formats the given [status] into a styled string.
  static String format(DartalyzerStatus status) {
    final buffer = StringBuffer();
    buffer.writeln('=== Project Status ==='.withColor(ConsoleColor.cyan));
    buffer.writeln(
      '  Name: ${status.projectName}'.withColor(ConsoleColor.white),
    );
    buffer.writeln(
      '  Path: ${status.projectPath}'.withColor(ConsoleColor.grey),
    );
    buffer.writeln(
      '  Configuration: ${status.isInitialized ? "Initialized (.dartalyzer/config.json)" : "Default (uninitialized)"}'
          .withColor(
            status.isInitialized ? ConsoleColor.green : ConsoleColor.yellow,
          ),
    );
    buffer.writeln(
      '  Documentation: ${status.hasDocumentation ? "Generated (.dartalyzer/docs/)" : "Not generated"}'
          .withColor(ConsoleColor.grey),
    );

    buffer.writeln('\n=== Persistent Index ==='.withColor(ConsoleColor.cyan));
    final idx = status.indexStatus;
    if (!idx.exists) {
      buffer.writeln(
        '  Status: Missing (run "dartalyzer index" to build)'.withColor(
          ConsoleColor.yellow,
        ),
      );
    } else {
      final statusColor = idx.status == ProcessingStatus.ready
          ? ConsoleColor.green
          : ConsoleColor.red;
      buffer.writeln('  Status: ${idx.status.name}'.withColor(statusColor));
      buffer.writeln('  Freshness: ${idx.freshness.name}');
      buffer.writeln('  Completeness: ${idx.completeness.name}');
      if (idx.generationId != null) {
        buffer.writeln('  Generation ID: ${idx.generationId}');
      }
      if (idx.lastCommittedAt != null) {
        buffer.writeln('  Last Committed: ${idx.lastCommittedAt!.toLocal()}');
      }
      buffer.writeln('  Indexed Entities:');
      buffer.writeln('    - Files: ${idx.fileCount}');
      buffer.writeln('    - Declarations: ${idx.symbolCount}');
      buffer.writeln('    - Relationships: ${idx.relationshipCount}');
      buffer.writeln('    - Diagnostics: ${idx.diagnosticCount}');
    }

    if (idx.operationalErrors.isNotEmpty) {
      buffer.writeln(
        '\n=== Operational Errors ==='.withColor(ConsoleColor.red),
      );
      for (final err in idx.operationalErrors) {
        buffer.writeln('  - $err'.withColor(ConsoleColor.red));
      }
    }

    return buffer.toString();
  }
}
