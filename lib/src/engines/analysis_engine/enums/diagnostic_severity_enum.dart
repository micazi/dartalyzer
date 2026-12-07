/// Severity levels for Dart analyzer diagnostics.
enum DiagnosticSeverity {
  error('error'),
  warning('warning'),
  info('info'),
  lint('lint');

  final String label;
  const DiagnosticSeverity(this.label);

  static DiagnosticSeverity fromLabel(String label) {
    return DiagnosticSeverity.values.firstWhere(
      (s) => s.label == label,
      orElse: () =>
          throw ArgumentError('Unknown DiagnosticSeverity label: $label'),
    );
  }
}
