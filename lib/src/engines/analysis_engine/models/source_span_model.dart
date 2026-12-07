/// Represents an exact source code location in a project file.
final class SourceSpan {
  /// The project-relative path of the file.
  final String filePath;

  /// The 1-indexed starting line number.
  final int startLine;

  /// The 1-indexed starting column number.
  final int startColumn;

  /// The 1-indexed ending line number.
  final int endLine;

  /// The 1-indexed ending column number.
  final int endColumn;

  /// The 0-indexed byte offset in the source file.
  final int offset;

  /// The character length of the span.
  final int length;

  const SourceSpan({
    required this.filePath,
    required this.startLine,
    required this.startColumn,
    required this.endLine,
    required this.endColumn,
    required this.offset,
    required this.length,
  });

  Map<String, dynamic> toJson() => {
    'file_path': filePath,
    'start_line': startLine,
    'start_column': startColumn,
    'end_line': endLine,
    'end_column': endColumn,
    'offset': offset,
    'length': length,
  };

  factory SourceSpan.fromJson(Map<String, dynamic> json) => SourceSpan(
    filePath: json['file_path'] as String,
    startLine: json['start_line'] as int,
    startColumn: json['start_column'] as int,
    endLine: json['end_line'] as int,
    endColumn: json['end_column'] as int,
    offset: json['offset'] as int,
    length: json['length'] as int,
  );

  @override
  String toString() => '$filePath:$startLine:$startColumn';
}
