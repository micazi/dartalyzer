import 'package:darted_cli/ascii_art_module.dart';
import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import 'commands/clean_command.dart';
import 'commands/docs_command.dart';
import 'commands/index_command.dart';
import 'commands/init_command.dart';
import 'commands/mcp_command.dart';
import 'commands/query/query_command.dart';
import 'commands/status_command.dart';
import 'commands/watch_command.dart';

/// Central entrypoint and command tree configuration for the Dartalyzer CLI.
abstract final class DartalyzerCli {
  /// Name of the CLI package.
  static const String packageName = 'dartalyzer';

  /// Current version of the CLI tool.
  static const String packageVersion = '1.1.0';

  /// Builds the boxed help layout featuring compact ASCII art at the top.
  static Future<String> buildEntryBanner([
    List<DartedCommand>? commandsTree,
  ]) async {
    String ascii;
    try {
      ascii = await AsciiArtModule.textToAscii(
        'Dartalyzer',
        font: AsciiFont.slant,
        beforeEachLine: '| ',
        color: ConsoleColor.cyan,
      );
    } catch (_) {
      ascii = '''
|     ____             __        __                     
|    / __ \\____ ______/ /_____ _/ /_  ______zer         
|   / / / / __ `/ ___/ __/ __ `/ / / / /_  /            
|  / /_/ / /_/ / /  / /_/ /_/ / / /_/ / / /_            
| /_____/\\__,_/_/   \\__/\\__,_/_/\\__, / /___/            
|                              /____/                   
''';
    }

    final tree = commandsTree ?? buildCommandsTree();
    final buffer = StringBuffer();
    buffer.writeln('|======');
    buffer.writeln('|');
    buffer.write(ascii);
    buffer.writeln(
      'Dartalyzer — Local-First, Deterministic Code Intelligence for Dart & Flutter'
          .withColor(ConsoleColor.grey),
    );
    buffer.writeln('|');
    buffer.writeln('| Usage: dartalyzer <command> [arguments] [flags]');
    buffer.writeln('|');
    if (tree.isNotEmpty) {
      buffer.writeln('| Available Commands:');
      for (final cmd in tree) {
        buffer.writeln(
          '|   ${cmd.name.padRight(12)} ${cmd.helperDescription ?? ''}',
        );
      }
      buffer.writeln('|');
    }
    buffer.writeln('| Global Flags:');
    buffer.writeln('|   --help, -h       Show this help message.');
    buffer.writeln('|   --version, -v    Show installed version.');
    buffer.writeln('|');
    buffer.writeln('|======');
    return buffer.toString();
  }

  /// Formats the version response string.
  static String versionResponse() {
    final buffer = StringBuffer();

    buffer.writeln('|======');
    buffer.writeln('|');
    buffer.writeln('|  $packageName version $packageVersion');
    buffer.writeln('|');
    buffer.writeln('|======');

    return buffer.toString();
  }

  /// Composes and returns the complete tree of registered CLI commands.
  static List<DartedCommand> buildCommandsTree({
    List<DartedCommand>? additionalCommands,
  }) {
    final commands = <DartedCommand>[
      createInitCommand(),
      createIndexCommand(),
      createWatchCommand(),
      createDocsCommand(),
      createQueryCommand(),
      createStatusCommand(),
      createCleanCommand(),
      createMcpCommand(),
    ];
    if (additionalCommands != null) {
      commands.addAll(additionalCommands);
    }
    return commands;
  }

  /// Runs the Dartalyzer CLI entrypoint, executing parsed commands or rendering help.
  static Future<void> run(
    List<String> input, {
    List<DartedCommand>? commandsTree,
  }) async {
    final tree = commandsTree ?? buildCommandsTree();
    await dartedEntry(
      input: input,
      commandsTree: tree,
      customEntryHelper: buildEntryBanner,
      customVersionResponse: versionResponse,
    );
  }

  /// Executes the Dartalyzer CLI programmatically for testing purposes.
  static Future<DartedExecutionResult> execute(
    List<String> input, {
    List<DartedCommand>? commandsTree,
  }) async {
    final tree = commandsTree ?? buildCommandsTree();
    return dartedExecute(
      input: input,
      commandsTree: tree,
      customEntryHelper: buildEntryBanner,
      customVersionResponse: versionResponse,
    );
  }
}
