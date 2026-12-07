/// Dartalyzer — Local-First, Deterministic Code Intelligence for Dart & Flutter
///
/// Dartalyzer models, analyzes, indexes, and reacts to Dart and Flutter codebases
/// with 100% deterministic precision. It is designed to empower developer tooling,
/// CLI workflows, IDE integrations, and AI coding agents with verified project context.
///
/// ## Architectural Overview
///
/// Dartalyzer is organized into **Three Core Engines** composed by an encapsulating
/// **Reactive Coordinator**:
///
/// 1. **Engine 1: Project Engine** ([DartalyzerProject])
///    - Discovers project roots, workspace configurations, source roots, and Dart source files.
///    - Parses and models package manifests (`pubspec.yaml`), lockfiles (`pubspec.lock`),
///      and package configurations (`package_config.json`).
///    - Generates standardized human-readable documentation under `.dartalyzer/docs/`
///      via [DartalyzerCoordinator.writeDocumentation].
///
/// 2. **Engine 2: Analysis Engine** ([DartalyzerAnalysisEngine])
///    - Performs deep, deterministic AST parsing and semantic analysis via `package:analyzer`.
///    - Extracts symbols with canonical deterministic IDs (`SymbolId`), inheritance hierarchies,
///      and call graphs.
///    - Gathers compiler errors, warnings, and lints into structured diagnostic models.
///
/// 3. **Engine 3: Index Engine** ([DartalyzerIndexEngine], [DartalyzerIndex])
///    - Compiles project topology and analysis snapshots into a persistent SQLite index
///      (`.dart_tool/dartalyzer/index.db`).
///    - Exposes high-performance queries for symbol lookup, type hierarchies, callers/callees,
///      and compiler diagnostics.
///    - Provides fast full-text lexical search powered by SQLite FTS5 with BM25 ranking.
///
/// 4. **The Reactive Coordinator** ([DartalyzerCoordinator])
///    - Encapsulates and coordinates all three engines.
///    - Manages authoritative, content-hashed disk reconciliation (`reconcile()`).
///    - Diffs AST declaration signatures to distinguish internal modifications from public API changes.
///    - Performs pre-commit validation to safely abort transactions if disk files change mid-flight.
///    - Provides background filesystem watching with burst debouncing (`watch()`).
///
/// ## Quick Start
///
/// ```dart
/// import 'package:dartalyzer/dartalyzer.dart';
///
/// void main() async {
///   // 1. Open the coordinator for any path inside a Dart/Flutter project
///   final coordinator = await DartalyzerCoordinator.open('.');
///
///   // 2. Build or open the persistent SQLite index
///   final index = await coordinator.buildIndex();
///
///   // 3. Query symbols and inspect relationships
///   final matches = await index.findByName('AuthService');
///   for (final symbol in matches) {
///     print('Found: ${symbol.id} (${symbol.kind.label})');
///     final callers = await index.getCallers(symbol.id);
///     print('Callers: ${callers.length}');
///   }
///
///   // 4. Perform lexical search with SQLite FTS5
///   final hits = await index.searchLexical('login token');
///   for (final hit in hits) {
///     print('${hit.symbol.name} (score: ${hit.rank})');
///   }
///
///   // 5. Authoritative on-demand reconciliation
///   final result = await coordinator.reconcile();
///   print('Reconciled in ${result.elapsed.inMilliseconds}ms');
///
///   // 6. Start continuous live watching
///   final session = await coordinator.watch();
///   session.events.listen((event) {
///     if (event is IndexCommittedEvent) {
///       print('Index generation ${event.generationId} committed');
///     }
///   });
///
///   // Clean up
///   // await session.close();
///   // await index.close();
/// }
/// ```
library;

// ─── 1. Reactive Coordinator & Orchestration ─────────────────────────
export 'src/coordinator/clean_result.dart';
export 'src/coordinator/dartalyzer_coordinator.dart';
export 'src/coordinator/documentation/documentation_service.dart'
    show DocumentationResult;
export 'src/coordinator/events/reactive_events.dart';
export 'src/coordinator/index_result.dart';
export 'src/coordinator/orchestration_result.dart';
export 'src/coordinator/reconciliation_result.dart';
export 'src/coordinator/watcher/filesystem_watcher.dart' show ReactiveSession;

// ─── 2. Configuration & Unified Status ────────────────────────────────
export 'src/engines/shared/models/coordinator_status_model.dart';
export 'src/engines/shared/models/dartalyzer_config_model.dart';

// ─── 3. Index & Search Contracts ─────────────────────────────────────
export 'src/engines/index_engine/contracts/dartalyzer_index_contract.dart'
    show DartalyzerIndex, IndexStatistics, SymbolQuery, SymbolSearchResult;

// ─── 4. Code Intelligence Models ─────────────────────────────────────
export 'src/engines/analysis_engine/enums/diagnostic_severity_enum.dart';
export 'src/engines/analysis_engine/enums/relationship_kind_enum.dart';
export 'src/engines/analysis_engine/enums/symbol_kind_enum.dart';
export 'src/engines/analysis_engine/models/dart_diagnostic_model.dart';
export 'src/engines/analysis_engine/models/dart_relationship_model.dart';
export 'src/engines/analysis_engine/models/dart_symbol_model.dart';
export 'src/engines/analysis_engine/models/dartalyzer_analysis_snapshot_model.dart';
export 'src/engines/analysis_engine/models/dartalyzer_diagnostic_report_model.dart';
export 'src/engines/analysis_engine/models/source_span_model.dart';
export 'src/engines/analysis_engine/models/symbol_id_model.dart';

// ─── 5. Project Topology Models ──────────────────────────────────────
export 'src/engines/project_engine/enums/dependency_scope_enum.dart';
export 'src/engines/project_engine/enums/dependency_source_enum.dart';
export 'src/engines/project_engine/enums/source_root_kind_enum.dart';
export 'src/engines/project_engine/models/dart_dependency_model.dart';
export 'src/engines/project_engine/models/dart_package_manifest_model.dart';
export 'src/engines/project_engine/models/dart_project_snapshot_model.dart';
export 'src/engines/project_engine/models/dart_source_root_model.dart';
export 'src/engines/project_engine/models/dart_workspace_model.dart';
export 'src/engines/project_engine/models/local_package_info_model.dart';
export 'src/engines/project_engine/models/project_source_file_model.dart';
export 'src/engines/project_engine/models/resolved_dependency_model.dart';
export 'src/engines/project_engine/models/sdk_constraint_model.dart';

// ─── 6. Metadata, Status & State ─────────────────────────────────────
export 'src/engines/shared/enums/completeness_enum.dart';
export 'src/engines/shared/enums/dart_project_type_enum.dart';
export 'src/engines/shared/enums/freshness_enum.dart';
export 'src/engines/shared/enums/processing_status_enum.dart';
export 'src/engines/shared/models/index_status_model.dart';
export 'src/engines/shared/models/snapshot_metadata_model.dart';

// ─── 7. Configuration & File Policies ────────────────────────────────
export 'src/engines/shared/helpers/file_policy_helper.dart'
    show ProjectFilePolicy, DefaultFilePolicy;
export 'src/engines/shared/helpers/generated_file_classifier_helper.dart'
    show GeneratedFileClassifier;
export 'src/engines/shared/helpers/path_helper.dart' show PathHelper;

// ─── 8. Exceptions ───────────────────────────────────────────────────
export 'src/engines/shared/models/dartalyzer_exception_model.dart';
