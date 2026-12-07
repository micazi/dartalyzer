/// The kind of a discovered source root directory.
enum SourceRootKind {
  /// The `lib/` directory — public library code.
  library,

  /// The `test/` directory — unit/widget tests.
  test,

  /// The `integration_test/` directory — integration tests.
  integrationTest,

  /// The `bin/` directory — executable entry points.
  executable,

  /// The `tool/` directory — project-specific tooling scripts.
  tool,

  /// The `example/` directory — usage examples.
  example;

  /// The conventional directory name for this source root kind.
  String get directoryName => switch (this) {
    SourceRootKind.library => 'lib',
    SourceRootKind.test => 'test',
    SourceRootKind.integrationTest => 'integration_test',
    SourceRootKind.executable => 'bin',
    SourceRootKind.tool => 'tool',
    SourceRootKind.example => 'example',
  };

  @override
  String toString() => directoryName;
}
