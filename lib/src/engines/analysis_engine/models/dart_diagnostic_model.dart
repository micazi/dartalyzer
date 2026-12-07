import '../enums/diagnostic_severity_enum.dart';
import 'source_span_model.dart';

/// Represents a compiler diagnostic (error, warning, lint) discovered during analysis.
final class DartalyzerDiagnostic {
  /// The diagnostic error code (e.g., `unused_import`, `undefined_identifier`).
  final String code;

  /// The human-readable message explaining the issue.
  final String message;

  /// The severity of the diagnostic.
  final DiagnosticSeverity severity;

  /// The location in the source code where the diagnostic was flagged.
  final SourceSpan location;

  /// Optional suggested fix or correction.
  final String? correction;

  const DartalyzerDiagnostic({
    required this.code,
    required this.message,
    required this.severity,
    required this.location,
    this.correction,
  });

  Map<String, dynamic> toJson() => {
    'code': code,
    'message': message,
    'severity': severity.label,
    'location': location.toJson(),
    if (correction != null) 'correction': correction,
  };

  factory DartalyzerDiagnostic.fromJson(Map<String, dynamic> json) =>
      DartalyzerDiagnostic(
        code: json['code'] as String,
        message: json['message'] as String,
        severity: DiagnosticSeverity.fromLabel(json['severity'] as String),
        location: SourceSpan.fromJson(json['location'] as Map<String, dynamic>),
        correction: json['correction'] as String?,
      );

  @override
  String toString() => '[$severity] $code: $message at $location';
}
