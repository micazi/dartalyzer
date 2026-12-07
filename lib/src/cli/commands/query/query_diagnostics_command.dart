import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../../engines/analysis_engine/enums/diagnostic_severity_enum.dart';
import '../../cli_context.dart';
import '../../formatters/query_formatter.dart';
import 'query_helper.dart';

/// Creates the `diagnostics` subcommand for querying analyzer warnings and errors.
DartedCommand createQueryDiagnosticsCommand() {
  return DartedCommand(
    name: 'diagnostics',
    helperDescription:
        'Queries compiler and analyzer diagnostics from the index.',
    arguments: [
      DartedArgument(
        name: 'severity',
        abbreviation: 's',
        description: 'Filter by severity (error, warning, info, lint)',
      ),
      DartedArgument(
        name: 'file',
        abbreviation: 'f',
        description: 'Filter by project-relative file path',
      ),
      DartedArgument(
        name: 'limit',
        abbreviation: 'l',
        defaultValue: '100',
        description: 'Maximum diagnostics to return (default: 100)',
      ),
      CliContext.pathArgument(),
    ],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      DiagnosticSeverity? severity;
      final sevStr = arguments?['severity']?.toString().toLowerCase().trim();
      if (sevStr != null && sevStr.isNotEmpty) {
        try {
          severity = DiagnosticSeverity.fromLabel(sevStr);
        } catch (_) {}
      }

      final rawFile = arguments?['file']?.toString().trim();
      final filePath = (rawFile != null && rawFile.isNotEmpty) ? rawFile : null;
      final limit =
          int.tryParse(arguments?['limit']?.toString() ?? '100') ?? 100;

      await QueryHelper.executeIndexQuery(
        targetPath: targetPath,
        isJson: isJson,
        action: (_, index) async {
          final diags = await index.getDiagnostics(
            severity: severity,
            filePath: filePath,
            limit: limit,
          );
          ConsoleHelper.write(
            QueryFormatter.formatDiagnostics(diags, isJson: isJson),
          );
        },
      );
    },
  );
}
