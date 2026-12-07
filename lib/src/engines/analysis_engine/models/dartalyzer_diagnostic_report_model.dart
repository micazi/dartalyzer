import '../enums/diagnostic_severity_enum.dart';
import 'dart_diagnostic_model.dart';

/// A lightweight report containing only compiler diagnostics (errors, warnings, lints).
///
/// Designed for fast AI feedback loops and CI checks without the computational
/// overhead of extracting the full AST symbol table and relationship graph.
final class DartalyzerDiagnosticReport {
  /// The project name.
  final String projectName;

  /// All diagnostics discovered during the diagnostic pass.
  final List<DartalyzerDiagnostic> diagnostics;

  /// When this report was generated.
  final DateTime createdAt;

  DartalyzerDiagnosticReport({
    required this.projectName,
    required this.diagnostics,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Whether any compilation errors exist.
  bool get hasErrors =>
      diagnostics.any((d) => d.severity == DiagnosticSeverity.error);

  /// Whether any warnings exist.
  bool get hasWarnings =>
      diagnostics.any((d) => d.severity == DiagnosticSeverity.warning);

  /// Total count of errors.
  int get errorCount =>
      diagnostics.where((d) => d.severity == DiagnosticSeverity.error).length;

  /// Total count of warnings.
  int get warningCount =>
      diagnostics.where((d) => d.severity == DiagnosticSeverity.warning).length;

  /// Total count of lints.
  int get lintCount =>
      diagnostics.where((d) => d.severity == DiagnosticSeverity.lint).length;

  /// Only compile errors.
  List<DartalyzerDiagnostic> get errors => diagnostics
      .where((d) => d.severity == DiagnosticSeverity.error)
      .toList(growable: false);

  /// Only warnings.
  List<DartalyzerDiagnostic> get warnings => diagnostics
      .where((d) => d.severity == DiagnosticSeverity.warning)
      .toList(growable: false);

  /// Only lints.
  List<DartalyzerDiagnostic> get lints => diagnostics
      .where((d) => d.severity == DiagnosticSeverity.lint)
      .toList(growable: false);

  /// Returns diagnostics for a specific project-relative file.
  List<DartalyzerDiagnostic> diagnosticsForFile(String relativePath) {
    return diagnostics
        .where((d) => d.location.filePath == relativePath)
        .toList(growable: false);
  }

  /// Formats the diagnostics into a clean, markdown-friendly string for AI agents or console output.
  String toFormattedString() {
    final buffer = StringBuffer();
    if (diagnostics.isEmpty) {
      buffer.writeln(
        '✅ No compiler diagnostics or lints detected in $projectName.',
      );
      return buffer.toString();
    }

    buffer.writeln(
      'Found ${diagnostics.length} diagnostic issues in $projectName:',
    );
    buffer.writeln('• Errors: $errorCount');
    buffer.writeln('• Warnings: $warningCount');
    buffer.writeln('• Lints: $lintCount');
    buffer.writeln();

    for (final d in diagnostics) {
      final icon = switch (d.severity) {
        DiagnosticSeverity.error => '🔴 [ERROR]',
        DiagnosticSeverity.warning => '🟡 [WARNING]',
        DiagnosticSeverity.lint => '🔵 [LINT]',
        DiagnosticSeverity.info => 'ℹ️ [INFO]',
      };
      buffer.writeln(
        '$icon ${d.location.filePath}:${d.location.startLine}:${d.location.startColumn}',
      );
      buffer.writeln('   Code: ${d.code}');
      buffer.writeln('   Message: ${d.message}');
      if (d.correction != null) {
        buffer.writeln('   Fix: ${d.correction}');
      }
      buffer.writeln();
    }

    return buffer.toString().trimRight();
  }

  Map<String, dynamic> toJson() => {
    'project_name': projectName,
    'created_at': createdAt.toIso8601String(),
    'error_count': errorCount,
    'warning_count': warningCount,
    'lint_count': lintCount,
    'diagnostics': diagnostics.map((d) => d.toJson()).toList(),
  };

  factory DartalyzerDiagnosticReport.fromJson(Map<String, dynamic> json) =>
      DartalyzerDiagnosticReport(
        projectName: json['project_name'] as String,
        diagnostics: (json['diagnostics'] as List<dynamic>)
            .map(
              (e) => DartalyzerDiagnostic.fromJson(e as Map<String, dynamic>),
            )
            .toList(),
        createdAt: DateTime.parse(json['created_at'] as String),
      );

  @override
  String toString() =>
      'DartalyzerDiagnosticReport($projectName: $errorCount errors, $warningCount warnings, $lintCount lints)';
}
