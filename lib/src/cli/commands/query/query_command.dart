import 'dart:convert';

import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../cli_context.dart';
import 'query_callees_command.dart';
import 'query_callers_command.dart';
import 'query_diagnostics_command.dart';
import 'query_hierarchy_command.dart';
import 'query_references_command.dart';
import 'query_search_command.dart';
import 'query_stats_command.dart';
import 'query_symbol_command.dart';

/// Creates the parent `query` command hierarchy aggregating all index query subcommands.
DartedCommand createQueryCommand() {
  final subCommands = [
    createQuerySearchCommand(),
    createQuerySymbolCommand(),
    createQueryCallersCommand(),
    createQueryCalleesCommand(),
    createQueryReferencesCommand(),
    createQueryHierarchyCommand(),
    createQueryDiagnosticsCommand(),
    createQueryStatsCommand(),
  ];

  return DartedCommand(
    name: 'query',
    helperDescription:
        'Queries code intelligence from the persistent SQLite index.',
    arguments: [CliContext.pathArgument()],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    subCommands: subCommands,
    callback: (arguments, flags) async {
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      if (isJson) {
        ConsoleHelper.write(
          jsonEncode({
            'command': 'query',
            'description':
                'Queries code intelligence from the persistent SQLite index.',
            'subcommands': subCommands
                .map(
                  (c) => {
                    'name': c.name,
                    'description': c.helperDescription ?? '',
                  },
                )
                .toList(),
          }),
        );
        return;
      }

      final buffer = StringBuffer();
      buffer.writeln('|======');
      buffer.writeln('|');
      buffer.writeln(
        '| Dartalyzer Query — Index Exploration'.withColor(ConsoleColor.cyan),
      );
      buffer.writeln(
        '| Queries code intelligence from the persistent SQLite index.'
            .withColor(ConsoleColor.grey),
      );
      buffer.writeln('|');
      buffer.writeln(
        '| Usage: dartalyzer query <subcommand> [arguments] [flags]',
      );
      buffer.writeln('|');
      buffer.writeln('| Available Sub-commands:');
      for (final sub in subCommands) {
        buffer.writeln(
          '|   ${sub.name.padRight(14)} ${sub.helperDescription ?? ''}',
        );
      }
      buffer.writeln('|');
      buffer.writeln('| Flags:');
      buffer.writeln('|   --help, -h       Show help for query subcommands.');
      buffer.writeln('|   --json, -j       Outputs strictly valid JSON.');
      buffer.writeln('|   --verbose, -ver  Enables verbose logging.');
      buffer.writeln('|');
      buffer.writeln('|======');

      ConsoleHelper.write(buffer.toString());
    },
  );
}
