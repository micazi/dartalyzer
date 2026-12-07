import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';

import '../enums/diagnostic_severity_enum.dart';
import '../models/dart_diagnostic_model.dart';
import '../models/source_span_model.dart';

/// Helper for extracting and mapping analyzer diagnostics into Dartalyzer models.
final class DiagnosticExtractor {
  const DiagnosticExtractor();

  List<DartalyzerDiagnostic> extract(
    ResolvedUnitResult result, {
    required String relativePath,
  }) {
    final lineInfo = result.lineInfo;
    final diagnostics = <DartalyzerDiagnostic>[];

    for (final diag in result.diagnostics) {
      final start = lineInfo.getLocation(diag.offset);
      final end = lineInfo.getLocation(diag.offset + diag.length);

      final span = SourceSpan(
        filePath: relativePath,
        startLine: start.lineNumber,
        startColumn: start.columnNumber,
        endLine: end.lineNumber,
        endColumn: end.columnNumber,
        offset: diag.offset,
        length: diag.length,
      );

      final severity = _mapSeverity(diag);

      diagnostics.add(
        DartalyzerDiagnostic(
          code: diag.diagnosticCode.lowerCaseName,
          message: diag.message,
          severity: severity,
          location: span,
          correction: diag.correctionMessage,
        ),
      );
    }

    return diagnostics;
  }

  DiagnosticSeverity _mapSeverity(Diagnostic diag) {
    if (diag.diagnosticCode.type.name == 'LINT') {
      return DiagnosticSeverity.lint;
    }

    return switch (diag.severity) {
      Severity.error => DiagnosticSeverity.error,
      Severity.warning => DiagnosticSeverity.warning,
      Severity.info => DiagnosticSeverity.info,
    };
  }
}
