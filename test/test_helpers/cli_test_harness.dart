import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:darted_cli/darted_cli.dart';
import 'package:path/path.dart' as p;

/// Encapsulates the execution result of running a Dartalyzer CLI command in test harness.
class CliExecutionResult {
  /// Exit code returned by execution (0 for success).
  final int exitCode;

  /// Whether the command succeeded.
  bool get isSuccess => exitCode == 0;

  /// Captured text written to stdout during execution.
  final String stdout;

  /// Captured text written to stderr during execution.
  final String stderr;

  /// Message produced by darted_cli execution (help banner or error message).
  final String? message;

  /// Unhandled error object if execution threw.
  final Object? error;

  /// The parsed command result, if available.
  final ParsedCommandResult? parsedCommand;

  const CliExecutionResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.message,
    this.error,
    this.parsedCommand,
  });

  /// Safely parses stdout as JSON. Returns null if stdout is empty or not valid JSON.
  dynamic get json {
    final trimmed = stdout.trim();
    if (trimmed.isEmpty) return null;
    try {
      return jsonDecode(trimmed);
    } catch (_) {
      return null;
    }
  }

  /// Parses stdout as a JSON map. Throws FormatException if invalid.
  Map<String, dynamic> get jsonMap {
    final parsed = json;
    if (parsed is Map<String, dynamic>) return parsed;
    throw FormatException('Captured stdout is not a JSON Map: $stdout');
  }

  /// Parses stdout as a JSON list. Throws FormatException if invalid.
  List<dynamic> get jsonList {
    final parsed = json;
    if (parsed is List<dynamic>) return parsed;
    throw FormatException('Captured stdout is not a JSON List: $stdout');
  }

  @override
  String toString() =>
      'CliExecutionResult(exitCode: $exitCode, stdout: $stdout, stderr: $stderr, message: $message, error: $error)';
}

/// In-memory Stdout implementation for capturing output streams without console noise.
class _MemoryStdout implements Stdout {
  final StringBuffer buffer = StringBuffer();

  @override
  Encoding encoding = utf8;

  @override
  void write(Object? object) => buffer.write(object);

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);

  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      buffer.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => buffer.writeCharCode(charCode);

  @override
  void add(List<int> data) =>
      buffer.write(utf8.decode(data, allowMalformed: true));

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream<List<int>> stream) async {
    await for (final data in stream) {
      add(data);
    }
  }

  @override
  Future flush() async {}

  @override
  Future close() async {}

  @override
  Future get done => Future.value();

  @override
  bool get hasTerminal => false;

  @override
  IOSink get nonBlocking => this;

  @override
  bool get supportsAnsiEscapes => false;

  @override
  int get terminalColumns => 80;

  @override
  int get terminalLines => 25;

  @override
  String get lineTerminator => '\n';

  @override
  set lineTerminator(String _) {}
}

/// Test harness for executing CLI commands hermetically with captured console streams.
abstract final class CliTestHarness {
  /// Runs a CLI command through [DartalyzerCli.execute], capturing stdout and stderr in-memory.
  static Future<CliExecutionResult> run(
    List<String> input, {
    List<DartedCommand>? commandsTree,
  }) async {
    final stdoutMemory = _MemoryStdout();
    final stderrMemory = _MemoryStdout();

    final result = await IOOverrides.runZoned(
      () => DartalyzerCli.execute(input, commandsTree: commandsTree),
      stdout: () => stdoutMemory,
      stderr: () => stderrMemory,
    );

    return CliExecutionResult(
      exitCode: result.exitCode,
      stdout: stdoutMemory.buffer.toString(),
      stderr: stderrMemory.buffer.toString(),
      message: result.message,
      error: result.error,
      parsedCommand: result.parsedCommand,
    );
  }

  /// Creates a temporary project workspace with pubspec.yaml and optional library files.
  static Directory createTempProject({
    String name = 'harness_sample',
    Map<String, String>? files,
  }) {
    final tempDir = Directory.systemTemp.createTempSync('dartalyzer_test_');

    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: $name
environment:
  sdk: '>=3.0.0 <4.0.0'
''');

    if (files != null) {
      for (final entry in files.entries) {
        final filePath = p.join(tempDir.path, entry.key);
        Directory(p.dirname(filePath)).createSync(recursive: true);
        File(filePath).writeAsStringSync(entry.value);
      }
    }

    return tempDir;
  }

  /// Safely removes a temporary test workspace.
  static void deleteTempProject(Directory tempDir) {
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {
        // Ignored on cleanup
      }
    }
  }
}
