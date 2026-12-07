import 'package:dartalyzer/dartalyzer.dart';

/// Minimal example demonstrating [DartalyzerCoordinator] indexing and querying.
Future<void> main() async {
  final coordinator = await DartalyzerCoordinator.open('.');
  try {
    final index = await coordinator.buildIndex();
    final hits = await index.searchLexical('DartalyzerCoordinator');
    for (final hit in hits) {
      print('${hit.symbol.name} (${hit.symbol.kind.label})');
    }
  } finally {
    await coordinator.close();
  }
}
