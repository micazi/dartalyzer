import 'dart:convert';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/cli/exit_codes.dart';
import 'package:dartalyzer/src/cli/formatters/operation_formatter.dart';
import 'package:dartalyzer/src/cli/formatters/query_formatter.dart';
import 'package:dartalyzer/src/cli/formatters/status_formatter.dart';
import 'package:test/test.dart';

void main() {
  group('OperationFormatter', () {
    test(
      'formats successful and failed IndexResult and DocumentationResult',
      () {
        final meta = SnapshotMetadata.ready(
          generationId: 'gen_1',
          inputFingerprint: 'fp_1',
          unanalyzedFiles: ['lib/broken.dart'],
        );
        final okResult = IndexResult(
          isSuccess: true,
          operationKind: IndexOperationKind.initialBuild,
          updatedFiles: ['lib/a.dart'],
          deletedFiles: ['lib/old.dart'],
          metadata: meta,
          elapsed: const Duration(milliseconds: 42),
        );
        final okOut = OperationFormatter.formatIndex(okResult, verbose: true);
        expect(okOut, contains('Index Completed Successfully'));
        expect(okOut, contains('+ lib/a.dart'));
        expect(okOut, contains('- lib/old.dart'));
        expect(okOut, contains('Unanalyzed Files: 1'));

        final failResult = IndexResult(
          isSuccess: false,
          operationKind: IndexOperationKind.fullRebuild,
          metadata: meta.copyWith(status: ProcessingStatus.failed),
          elapsed: const Duration(milliseconds: 10),
          errorMessage: 'boom',
        );
        final failOut = OperationFormatter.formatIndex(failResult);
        expect(failOut, contains('Index Operation Failed'));
        expect(failOut, contains('Error: boom'));

        const docResult = DocumentationResult(
          outputDirectory: '/tmp/docs',
          writtenFiles: ['README.md', 'project.md'],
          elapsed: Duration(milliseconds: 5),
        );
        final docsOut = OperationFormatter.formatDocs(docResult);
        expect(docsOut, contains('Documentation Generated'));
        expect(docsOut, contains('README.md'));
      },
    );
  });

  group('QueryFormatter', () {
    final sym = DartalyzerSymbol(
      id: SymbolId.parse('package:demo/lib/a.dart#MyService'),
      name: 'MyService',
      kind: SymbolKind.class_,
      relativePath: 'lib/a.dart',
      location: const SourceSpan(
        filePath: 'lib/a.dart',
        startLine: 1,
        startColumn: 1,
        endLine: 10,
        endColumn: 2,
        offset: 0,
        length: 100,
      ),
      isPublic: true,
    );

    test(
      'formats search, callees, hierarchy, diagnostics, stats, and missing index',
      () {
        // Search JSON & text
        final searchJson = QueryFormatter.formatSearchResults([
          SymbolSearchResult(
            symbol: sym,
            matchSnippet: '<b>MyService</b>',
            rank: -1.5,
          ),
        ], isJson: true);
        expect(jsonDecode(searchJson), isList);
        expect(
          QueryFormatter.formatSearchResults(const []),
          contains('No matching symbols found'),
        );

        // Callees JSON & text
        final calleesJson = QueryFormatter.formatCallees(
          caller: 'main',
          callees: [sym],
          isJson: true,
        );
        expect((jsonDecode(calleesJson) as Map)['caller'], equals('main'));
        expect(
          QueryFormatter.formatCallees(caller: 'main', callees: const []),
          contains('No callees found'),
        );

        // Hierarchy JSON & text
        final hierarchyJson = QueryFormatter.formatHierarchy(
          symbol: 'MyService',
          superclass: sym,
          subclasses: [sym],
          implementations: [sym],
          isJson: true,
        );
        expect(
          (jsonDecode(hierarchyJson) as Map)['symbol'],
          equals('MyService'),
        );
        expect(
          QueryFormatter.formatHierarchy(
            symbol: 'MyService',
            subclasses: const [],
            implementations: const [],
          ),
          contains('None'),
        );

        // Diagnostics JSON & text
        final diag = DartalyzerDiagnostic(
          code: 'return_of_invalid_type',
          message: 'Bad return',
          severity: DiagnosticSeverity.error,
          location: sym.location,
        );
        final diagJson = QueryFormatter.formatDiagnostics([diag], isJson: true);
        expect(jsonDecode(diagJson), isList);
        expect(
          QueryFormatter.formatDiagnostics(const []),
          contains('No diagnostics found'),
        );

        // Stats JSON & text
        const stats = IndexStatistics(
          fileCount: 3,
          symbolCount: 12,
          relationshipCount: 8,
          diagnosticCount: 1,
        );
        expect(
          (jsonDecode(QueryFormatter.formatStats(stats, isJson: true))
              as Map)['file_count'],
          equals(3),
        );
        expect(QueryFormatter.formatStats(stats), contains('Declarations: 12'));

        // Index missing
        final missingJson = QueryFormatter.formatIndexMissing(
          path: '/proj',
          isJson: true,
        );
        expect((jsonDecode(missingJson) as Map)['index_missing'], isTrue);
        expect(
          QueryFormatter.formatIndexMissing(path: '/proj'),
          contains('dartalyzer index'),
        );

        // Callers with callSites only (empty callers list) must not say "No callers found."
        final rel = DartalyzerRelationship(
          fromId: sym.id,
          toId: sym.id,
          kind: RelationshipKind.calls_,
          location: sym.location,
          description: 'MyService calls MyService',
        );
        final callersWithSites = QueryFormatter.formatCallers(
          target: 'MyService',
          callers: const [],
          callSites: [rel],
        );
        expect(callersWithSites, contains('Total Call Sites: 1'));
        expect(callersWithSites, isNot(contains('No callers found')));

        // References JSON & text & empty
        final refsJson = QueryFormatter.formatReferences(
          target: 'MyService',
          resolvedTargetIds: [sym.id.canonicalValue],
          referencers: [sym],
          references: [rel],
          isJson: true,
        );
        final refsMap = jsonDecode(refsJson) as Map<String, dynamic>;
        expect(refsMap['target'], equals('MyService'));
        expect(refsMap['counts_by_kind'], equals({'calls': 1}));

        final refsText = QueryFormatter.formatReferences(
          target: 'MyService',
          resolvedTargetIds: [sym.id.canonicalValue],
          referencers: [sym],
          references: [rel],
        );
        expect(refsText, contains('References for: MyService'));
        expect(refsText, contains('Total References: 1'));
        expect(
          QueryFormatter.formatReferences(
            target: 'MyService',
            resolvedTargetIds: const [],
            referencers: const [],
            references: const [],
          ),
          contains('No references found'),
        );
      },
    );
  });

  group('StatusFormatter & ExitCodes', () {
    test(
      'formats missing and ready DartalyzerStatus and exposes POSIX codes',
      () {
        const missingStatus = DartalyzerStatus(
          projectPath: '/tmp/p',
          projectName: 'p',
          isInitialized: false,
          config: DartalyzerConfig.defaults,
          indexStatus: IndexStatus(
            exists: false,
            status: ProcessingStatus.missing,
            freshness: Freshness.stale,
            completeness: Completeness.empty,
          ),
          hasDocumentation: false,
        );
        expect(StatusFormatter.format(missingStatus), contains('Missing'));

        final readyStatus = DartalyzerStatus(
          projectPath: '/tmp/p',
          projectName: 'p',
          isInitialized: true,
          config: DartalyzerConfig.defaults,
          indexStatus: IndexStatus(
            exists: true,
            status: ProcessingStatus.ready,
            freshness: Freshness.current,
            completeness: Completeness.complete,
            generationId: 'g1',
            lastCommittedAt: DateTime.utc(2026, 12, 6),
            fileCount: 2,
            symbolCount: 5,
            relationshipCount: 3,
            diagnosticCount: 1,
            operationalErrors: ['minor warning'],
          ),
          hasDocumentation: true,
        );
        final readyText = StatusFormatter.format(readyStatus);
        expect(readyText, contains('Declarations: 5'));
        expect(readyText, contains('minor warning'));

        expect(ExitCodes.success, equals(0));
        expect(ExitCodes.error, equals(1));
        expect(ExitCodes.usage, equals(64));
        expect(ExitCodes.dataError, equals(65));
        expect(ExitCodes.noInput, equals(66));
        expect(ExitCodes.unavailable, equals(69));
        expect(ExitCodes.software, equals(70));
        expect(ExitCodes.ioError, equals(74));
      },
    );
  });
}
