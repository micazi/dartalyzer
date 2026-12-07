import 'dart:io';

import 'package:path/path.dart' as p;

/// Metadata describing a generated synthetic Dart codebase.
final class GeneratedProjectInfo {
  final String rootPath;
  final int fileCount;
  final int totalLines;
  final String localEditRelativePath;
  final String dependentTargetRelativePath;
  final List<String> dependentCallerRelativePaths;
  final List<String> editablePoolRelativePaths;

  const GeneratedProjectInfo({
    required this.rootPath,
    required this.fileCount,
    required this.totalLines,
    required this.localEditRelativePath,
    required this.dependentTargetRelativePath,
    required this.dependentCallerRelativePaths,
    required this.editablePoolRelativePaths,
  });
}

/// Generates realistic synthetic multi-module Dart codebases for scale and
/// sustained watch memory profiling.
abstract final class LargeProjectGenerator {
  /// Generates a valid Dart project under [rootPath] with approximately
  /// [fileCount] `.dart` files and [locPerFile] lines per file.
  static GeneratedProjectInfo generate({
    required String rootPath,
    int fileCount = 1000,
    int locPerFile = 110,
    int moduleCount = 20,
  }) {
    if (fileCount < 6) {
      throw ArgumentError.value(fileCount, 'fileCount', 'Must be at least 6.');
    }
    if (locPerFile < 20) {
      throw ArgumentError.value(
        locPerFile,
        'locPerFile',
        'Must be at least 20.',
      );
    }

    final rootDir = Directory(rootPath);
    if (!rootDir.existsSync()) {
      rootDir.createSync(recursive: true);
    }

    File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: synthetic_scale_pkg
description: Synthetic benchmark project for Dartalyzer scale verification.
version: 1.0.0
environment:
  sdk: "^3.13.4"
''');

    var createdFiles = 0;
    var totalLines = 0;

    void writeDartFile(String relPath, String content) {
      final file = File(p.join(rootPath, relPath));
      if (!file.parent.existsSync()) {
        file.parent.createSync(recursive: true);
      }
      file.writeAsStringSync(content);
      createdFiles++;
      totalLines += '\n'.allMatches(content).length;
    }

    // 1. Shared base entity
    const baseEntityContent = '''
/// Base entity contract shared across synthetic modules.
abstract class BaseEntity {
  /// Canonical identifier for this entity.
  String get entityId;

  /// Computes a deterministic checksum.
  int computeChecksum();
}
''';
    writeDartFile('lib/core/base_entity.dart', baseEntityContent);

    // 2. Dependent-scope target service + 3 callers
    const targetRelPath = 'lib/mod_00/target_service.dart';
    writeDartFile(
      targetRelPath,
      _buildTargetServiceSource(extraMethod: null, locPerFile: locPerFile),
    );

    final callerRelPaths = <String>[];
    for (var i = 1; i <= 3; i++) {
      final callerRel = 'lib/mod_00/target_caller_$i.dart';
      callerRelPaths.add(callerRel);
      writeDartFile(callerRel, _buildTargetCallerSource(i, locPerFile));
    }

    // 3. Remaining module files
    final remaining = fileCount - createdFiles;
    final effectiveModules = moduleCount.clamp(1, remaining);
    final modulePrevious = <int, String>{};
    final modulePreviousClass = <int, String>{};
    final leafCandidates = <String>[];

    for (var idx = 0; idx < remaining; idx++) {
      final modIndex = idx % effectiveModules;
      final modName = 'mod_${modIndex.toString().padLeft(2, '0')}';
      final fileName = 'entity_${idx.toString().padLeft(4, '0')}.dart';
      final relPath = 'lib/$modName/$fileName';
      final className = 'Entity${idx.toString().padLeft(4, '0')}';

      final linkPrev = idx >= effectiveModules && (idx % 3 != 0);
      final prevFile = linkPrev ? modulePrevious[modIndex] : null;
      final prevClass = linkPrev ? modulePreviousClass[modIndex] : null;

      final source = _buildModuleEntitySource(
        idx: idx,
        className: className,
        locPerFile: locPerFile,
        prevImportFile: prevFile,
        prevClassName: prevClass,
      );
      writeDartFile(relPath, source);

      if (idx % 3 == 0) {
        modulePrevious[modIndex] = fileName;
        modulePreviousClass[modIndex] = className;
      } else {
        leafCandidates.add(relPath);
      }
    }

    final editablePool = leafCandidates.isNotEmpty
        ? leafCandidates
        : ['lib/mod_00/entity_0000.dart'];
    final localEditRelPath = editablePool.last;

    return GeneratedProjectInfo(
      rootPath: rootPath,
      fileCount: createdFiles,
      totalLines: totalLines,
      localEditRelativePath: localEditRelPath,
      dependentTargetRelativePath: targetRelPath,
      dependentCallerRelativePaths: callerRelPaths,
      editablePoolRelativePaths: editablePool,
    );
  }

  /// Generates updated source for a body-only edit on a module entity file.
  static String buildEditedEntityBody({
    required String originalContent,
    required int iteration,
  }) {
    const marker = '// EDIT_MARKER';
    final replacement = 'return base + ${iteration + 17}; $marker\n';
    final lines = originalContent.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].contains(marker)) {
        lines[i] = '    $replacement'.trimRight();
        return lines.join('\n');
      }
    }
    return '$originalContent\n// Iteration $iteration\n';
  }

  /// Generates updated source for [target_service.dart] with a new public method.
  static String buildTargetServiceWithSignatureEdit({
    required int iteration,
    int locPerFile = 110,
  }) {
    return _buildTargetServiceSource(
      extraMethod:
          '  int computeVersionedScore$iteration(int x) => (seed + x) * ${iteration + 3};',
      locPerFile: locPerFile,
    );
  }

  static String _buildTargetServiceSource({
    required String? extraMethod,
    required int locPerFile,
  }) {
    final buf = StringBuffer()
      ..writeln("import '../core/base_entity.dart';")
      ..writeln()
      ..writeln('class TargetService extends BaseEntity {')
      ..writeln('  final int seed;')
      ..writeln('  const TargetService(this.seed);')
      ..writeln()
      ..writeln('  @override')
      ..writeln("  String get entityId => 'target_\$seed';")
      ..writeln()
      ..writeln('  @override')
      ..writeln('  int computeChecksum() => seed * 31;')
      ..writeln()
      ..writeln('  int computeScore(int factor) => (seed + factor) * 7;');

    if (extraMethod != null) {
      buf.writeln();
      buf.writeln(extraMethod);
    }

    var methodIdx = 0;
    while ('\n'.allMatches(buf.toString()).length < locPerFile - 2) {
      buf
        ..writeln()
        ..writeln('  int helperMetric$methodIdx(int input) {')
        ..writeln('    final base = (input + seed) * ${methodIdx + 3};')
        ..writeln('    return base ^ 0x5f;')
        ..writeln('  }');
      methodIdx++;
    }

    buf.writeln('}');
    return buf.toString();
  }

  static String _buildTargetCallerSource(int index, int locPerFile) {
    final buf = StringBuffer()
      ..writeln("import 'target_service.dart';")
      ..writeln()
      ..writeln('class TargetCaller$index {')
      ..writeln('  final TargetService service;')
      ..writeln('  const TargetCaller$index(this.service);')
      ..writeln()
      ..writeln('  int runCall(int factor) {')
      ..writeln('    return service.computeScore(factor + $index);')
      ..writeln('  }');

    var methodIdx = 0;
    while ('\n'.allMatches(buf.toString()).length < locPerFile - 2) {
      buf
        ..writeln()
        ..writeln('  int callerStep$methodIdx(int v) {')
        ..writeln('    return v + $index + $methodIdx;')
        ..writeln('  }');
      methodIdx++;
    }

    buf.writeln('}');
    return buf.toString();
  }

  static String _buildModuleEntitySource({
    required int idx,
    required String className,
    required int locPerFile,
    String? prevImportFile,
    String? prevClassName,
  }) {
    final buf = StringBuffer()..writeln("import '../core/base_entity.dart';");
    if (prevImportFile != null) {
      buf.writeln("import '$prevImportFile';");
    }
    buf
      ..writeln()
      ..writeln('class $className extends BaseEntity {')
      ..writeln('  final int seed;');
    if (prevClassName != null) {
      buf.writeln('  final $prevClassName? delegate;');
      buf.writeln('  const $className(this.seed, {this.delegate});');
    } else {
      buf.writeln('  const $className(this.seed);');
    }
    buf
      ..writeln()
      ..writeln('  @override')
      ..writeln("  String get entityId => '${className}_\$seed';")
      ..writeln()
      ..writeln('  @override')
      ..writeln('  int computeChecksum() {')
      ..writeln('    final base = seed * ${(idx % 19) + 1};');
    if (prevClassName != null) {
      buf.writeln('    final extra = delegate?.computeChecksum() ?? 0;');
      buf.writeln('    return base + extra; // EDIT_MARKER');
    } else {
      buf.writeln('    return base + 1; // EDIT_MARKER');
    }
    buf.writeln('  }');

    var methodIdx = 0;
    while ('\n'.allMatches(buf.toString()).length < locPerFile - 2) {
      buf
        ..writeln()
        ..writeln('  int computeWindow$methodIdx(int offset) {')
        ..writeln('    final local = (seed + offset) * ${methodIdx + 2};')
        ..writeln('    return local + ${idx % 17};')
        ..writeln('  }');
      methodIdx++;
    }

    buf.writeln('}');
    return buf.toString();
  }
}
