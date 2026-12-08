import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../coordinator/dartalyzer_coordinator.dart';
import '../../coordinator/watcher/filesystem_watcher.dart';
import '../cli_context.dart';
import '../formatters/operation_formatter.dart';

/// Creates the `watch` command definition for the Dartalyzer CLI.
///
/// Creates the `watch` command definition for the Dartalyzer CLI.
///
/// An optional [cancelTrigger] can be provided for controlled termination during tests.
DartedCommand createWatchCommand({Future<void>? cancelTrigger}) {
  return DartedCommand(
    name: 'watch',
    helperDescription:
        'Starts a live reactive watcher session, streaming debounced reconciliation events.',
    arguments: [
      CliContext.pathArgument(),
      DartedArgument(
        name: 'debounce',
        abbreviation: 'd',
        defaultValue: '250',
        isMainReq: false,
        description: 'Milliseconds to debounce rapid file event bursts',
      ),
    ],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final debounceRaw = arguments?['debounce'];
      final debounceMs = int.tryParse(debounceRaw?.toString() ?? '250') ?? 250;
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      DartalyzerCoordinator? coordinator;
      ReactiveSession? session;
      StreamSubscription<dynamic>? eventSub;
      StreamSubscription<ProcessSignal>? sigintSub;
      try {
        coordinator = await DartalyzerCoordinator.open(targetPath);
        session = await coordinator.watch(
          debounceDuration: Duration(milliseconds: debounceMs),
        );

        if (!isJson) {
          ConsoleHelper.write(
            'Watching for changes in $targetPath (debounce: ${debounceMs}ms)...'
                .withColor(ConsoleColor.grey),
          );
          ConsoleHelper.write(
            'Press Ctrl+C to terminate session.'.withColor(ConsoleColor.grey),
          );
        }

        eventSub = session.events.listen((event) {
          if (isJson) {
            ConsoleHelper.write(jsonEncode(event.toJson()));
          } else {
            ConsoleHelper.write(OperationFormatter.formatEvent(event));
          }
        });

        final exitCompleter = Completer<void>();

        if (cancelTrigger != null) {
          cancelTrigger.then((_) {
            if (!exitCompleter.isCompleted) exitCompleter.complete();
          });
        } else {
          try {
            sigintSub = ProcessSignal.sigint.watch().listen((_) {
              if (!exitCompleter.isCompleted) exitCompleter.complete();
            });
          } catch (_) {
            // Signal watching not supported on this platform/environment.
          }
        }

        await exitCompleter.future;

        if (!isJson) {
          ConsoleHelper.write(
            'Watcher session ended safely.'.withColor(ConsoleColor.grey),
          );
        }
      } catch (e) {
        if (isJson) {
          ConsoleHelper.write(
            jsonEncode({
              'watch_failed': true,
              'error': e.toString(),
              'path': targetPath,
            }),
          );
        } else {
          ConsoleHelper.write('Watcher error: $e'.withColor(ConsoleColor.red));
        }
        rethrow;
      } finally {
        await sigintSub?.cancel();
        await eventSub?.cancel();
        if (session != null && !session.isClosed) {
          await session.close();
        }
        if (coordinator != null && !coordinator.isClosed) {
          await coordinator.close();
        }
      }
    },
  );
}
