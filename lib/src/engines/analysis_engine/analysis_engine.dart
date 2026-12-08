import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:logging/logging.dart';

import 'package:path/path.dart' as p;

import '../project_engine/models/dart_project_snapshot_model.dart';
import '../shared/enums/completeness_enum.dart';
import '../shared/enums/freshness_enum.dart';
import '../shared/models/snapshot_metadata_model.dart';
import 'helpers/dart_sdk_locator_helper.dart';
import 'helpers/diagnostic_extractor_helper.dart';
import 'helpers/symbol_id_resolver_helper.dart';
import 'models/dart_diagnostic_model.dart';
import 'models/dart_relationship_model.dart';
import 'models/dart_symbol_model.dart';
import 'models/dartalyzer_analysis_snapshot_model.dart';
import 'models/dartalyzer_diagnostic_report_model.dart';
import 'visitors/relationship_visitor.dart';
import 'visitors/symbol_visitor.dart';

final _log = Logger('dartalyzer.analysis');

/// Primary entry point for Engine 2 (Analysis Engine).
///
/// Consumes a [DartalyzerProjectSnapshot] from Engine 1 and executes deterministic
/// Dart AST and semantic analysis via `package:analyzer`. Produces an immutable
/// [DartalyzerAnalysisSnapshot] containing symbols, relationships, diagnostics,
/// and explicit completeness records.
final class DartalyzerAnalysisEngine {
  const DartalyzerAnalysisEngine();

  /// Analyzes source files in [projectSnapshot].
  ///
  /// Can be restricted to specific [targetFiles] for partial reanalysis.
  /// If a long-lived [collection] is provided, it is reused to leverage cached
  /// analysis contexts; otherwise a temporary collection is created.
  static Future<DartalyzerAnalysisSnapshot> analyze(
    DartalyzerProjectSnapshot projectSnapshot, {
    bool includeGenerated = false,
    List<String>? targetFiles,
    AnalysisContextCollection? collection,
  }) async {
    _log.info('Beginning Dartalyzer analysis for: ${projectSnapshot.name}');

    final resolver = SymbolIdResolver(
      projectName: projectSnapshot.name,
      projectRoot: projectSnapshot.rootPath,
    );

    const diagnosticExtractor = DiagnosticExtractor();

    final allSymbols = <DartalyzerSymbol>[];
    final allRelationships = <DartalyzerRelationship>[];
    final allDiagnostics = <DartalyzerDiagnostic>[];
    final unanalyzedFiles = <String>[];
    final operationalErrors = <String>[];

    // Setup or reuse analyzer collection for the project root
    final effectiveCollection =
        collection ??
        AnalysisContextCollection(
          includedPaths: [projectSnapshot.rootPath],
          sdkPath: DartSdkLocator.requireSdkPath(
            projectRoot: projectSnapshot.rootPath,
          ),
        );
    final context = effectiveCollection.contextFor(projectSnapshot.rootPath);
    final session = context.currentSession;

    // Filter source files based on configuration
    final filesToAnalyze = projectSnapshot.sourceFiles
        .where((f) {
          if (!includeGenerated && f.isGenerated) return false;
          if (targetFiles != null && targetFiles.isNotEmpty) {
            return targetFiles.any(
              (target) =>
                  f.relativePath == target ||
                  f.absolutePath == target ||
                  p.normalize(f.relativePath) == p.normalize(target),
            );
          }
          return true;
        })
        .toList(growable: false);

    _log.info('Analyzing ${filesToAnalyze.length} source files');

    for (final file in filesToAnalyze) {
      try {
        final result = await session.getResolvedUnit(file.absolutePath);
        if (result is! ResolvedUnitResult) {
          _log.warning('Could not resolve unit: ${file.relativePath}');
          unanalyzedFiles.add(file.relativePath);
          continue;
        }

        // 1. Extract diagnostics (errors, warnings, lints)
        final diagnostics = diagnosticExtractor.extract(
          result,
          relativePath: file.relativePath,
        );
        allDiagnostics.addAll(diagnostics);

        // 2. Extract declarations & structural relationships
        final symbolVisitor = SymbolVisitor(
          projectName: projectSnapshot.name,
          relativePath: file.relativePath,
          lineInfo: result.lineInfo,
          resolver: resolver,
        );
        result.unit.accept(symbolVisitor);
        allSymbols.addAll(symbolVisitor.symbols);
        allRelationships.addAll(symbolVisitor.relationships);

        // 3. Extract semantic calls and invocations
        final relationshipVisitor = RelationshipVisitor(
          projectName: projectSnapshot.name,
          relativePath: file.relativePath,
          lineInfo: result.lineInfo,
          resolver: resolver,
        );
        result.unit.accept(relationshipVisitor);
        allRelationships.addAll(relationshipVisitor.relationships);
      } catch (e, st) {
        _log.warning('Error analyzing ${file.relativePath}: $e\n$st');
        unanalyzedFiles.add(file.relativePath);
        operationalErrors.add('${file.relativePath}: $e');
      }
    }

    // Sort symbols deterministically by canonical ID
    allSymbols.sort((a, b) => a.id.compareTo(b.id));

    // Deduplicate by discrete relationship occurrence (preserving distinct call/reference sites)
    final relationshipSet = <String>{};
    final uniqueRelationships = <DartalyzerRelationship>[];
    for (final r in allRelationships) {
      final loc = r.location;
      final key =
          '${r.fromId}|${r.kind.label}|${r.toId}|'
          '${loc?.filePath ?? ''}|${loc?.offset ?? -1}|${loc?.length ?? -1}';
      if (relationshipSet.add(key)) {
        uniqueRelationships.add(r);
      }
    }
    uniqueRelationships.sort((a, b) {
      final fromCmp = a.fromId.compareTo(b.fromId);
      if (fromCmp != 0) return fromCmp;
      final toCmp = a.toId.compareTo(b.toId);
      if (toCmp != 0) return toCmp;
      final kindCmp = a.kind.label.compareTo(b.kind.label);
      if (kindCmp != 0) return kindCmp;
      final fileCmp = (a.location?.filePath ?? '').compareTo(
        b.location?.filePath ?? '',
      );
      if (fileCmp != 0) return fileCmp;
      final offsetCmp = (a.location?.offset ?? 0).compareTo(
        b.location?.offset ?? 0,
      );
      if (offsetCmp != 0) return offsetCmp;
      return (a.location?.length ?? 0).compareTo(b.location?.length ?? 0);
    });

    // Sort diagnostics deterministically by file and line
    allDiagnostics.sort((a, b) {
      final fileCmp = a.location.filePath.compareTo(b.location.filePath);
      if (fileCmp != 0) return fileCmp;
      return a.location.startLine.compareTo(b.location.startLine);
    });

    final completeness = unanalyzedFiles.isEmpty
        ? (targetFiles == null ||
                  targetFiles.length >= projectSnapshot.sourceFiles.length
              ? Completeness.complete
              : Completeness.partial)
        : Completeness.partial;

    final metadata = SnapshotMetadata.ready(
      generationId: 'analysis_${DateTime.now().microsecondsSinceEpoch}',
      inputFingerprint: projectSnapshot.metadata.inputFingerprint,
      freshness: Freshness.current,
      completeness: completeness,
      unanalyzedFiles: unanalyzedFiles,
      operationalErrors: operationalErrors,
    );

    final snapshot = DartalyzerAnalysisSnapshot(
      projectSnapshot: projectSnapshot,
      symbols: allSymbols,
      relationships: uniqueRelationships,
      diagnostics: allDiagnostics,
      metadata: metadata,
      unanalyzedFiles: unanalyzedFiles,
    );

    _log.info(
      'Analysis complete: ${allSymbols.length} symbols, '
      '${uniqueRelationships.length} relationships, '
      '${allDiagnostics.length} diagnostics, '
      'completeness: $completeness',
    );

    return snapshot;
  }

  /// Quickly diagnoses compiler errors, warnings, and lints across the project
  /// or for specific [targetFiles] without extracting the symbol table or call graphs.
  static Future<DartalyzerDiagnosticReport> diagnose(
    DartalyzerProjectSnapshot projectSnapshot, {
    List<String>? targetFiles,
    bool includeGenerated = false,
  }) async {
    _log.info('Running diagnostic check for: ${projectSnapshot.name}');

    const diagnosticExtractor = DiagnosticExtractor();
    final allDiagnostics = <DartalyzerDiagnostic>[];

    final collection = AnalysisContextCollection(
      includedPaths: [projectSnapshot.rootPath],
      sdkPath: DartSdkLocator.requireSdkPath(
        projectRoot: projectSnapshot.rootPath,
      ),
    );
    final context = collection.contextFor(projectSnapshot.rootPath);
    final session = context.currentSession;

    final filesToAnalyze = projectSnapshot.sourceFiles
        .where((f) {
          if (!includeGenerated && f.isGenerated) return false;
          if (targetFiles != null && targetFiles.isNotEmpty) {
            return targetFiles.any(
              (target) =>
                  f.relativePath == target ||
                  f.absolutePath == target ||
                  p.normalize(f.relativePath) == p.normalize(target),
            );
          }
          return true;
        })
        .toList(growable: false);

    for (final file in filesToAnalyze) {
      try {
        final result = await session.getResolvedUnit(file.absolutePath);
        if (result is! ResolvedUnitResult) continue;

        final diags = diagnosticExtractor.extract(
          result,
          relativePath: file.relativePath,
        );
        allDiagnostics.addAll(diags);
      } catch (e) {
        _log.warning('Error diagnosing ${file.relativePath}: $e');
      }
    }

    allDiagnostics.sort((a, b) {
      final fileCmp = a.location.filePath.compareTo(b.location.filePath);
      if (fileCmp != 0) return fileCmp;
      return a.location.startLine.compareTo(b.location.startLine);
    });

    return DartalyzerDiagnosticReport(
      projectName: projectSnapshot.name,
      diagnostics: allDiagnostics,
    );
  }
}

/// Architectural alias for [DartalyzerAnalysisEngine] representing Engine 2.
typedef AnalysisEngine = DartalyzerAnalysisEngine;
