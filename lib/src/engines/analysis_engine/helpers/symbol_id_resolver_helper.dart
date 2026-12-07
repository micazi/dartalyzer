import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

import '../models/symbol_id_model.dart';

/// Helper to convert analyzer [Element] instances into canonical [SymbolId]s.
final class SymbolIdResolver {
  final String projectName;
  final String projectRoot;

  const SymbolIdResolver({
    required this.projectName,
    required this.projectRoot,
  });

  /// Resolves an [Element] to a canonical [SymbolId].
  SymbolId? resolveElement(Element element) {
    // Determine package name and relative file path
    final uri = element.firstFragment.libraryFragment?.source.uri;
    if (uri == null) return null;

    String pkg;
    String filePath;

    if (uri.isScheme('package')) {
      final segments = uri.pathSegments;
      if (segments.isEmpty) return null;
      pkg = segments.first;
      filePath = 'lib/${segments.sublist(1).join('/')}';
    } else if (uri.isScheme('dart')) {
      pkg = 'dart';
      filePath = uri.path;
    } else if (uri.isScheme('file')) {
      final absolutePath = uri.toFilePath();
      if (p.isWithin(projectRoot, absolutePath)) {
        pkg = projectName;
        filePath = p.relative(absolutePath, from: projectRoot);
      } else {
        pkg = 'external';
        filePath = absolutePath;
      }
    } else {
      pkg = uri.scheme;
      filePath = uri.path;
    }

    final qualifiedName = _buildQualifiedName(element);
    if (qualifiedName == null) return null;

    return SymbolId(
      packageName: pkg,
      filePath: filePath,
      qualifiedName: qualifiedName,
    );
  }

  /// Builds the qualified name (e.g. `ClassName.methodName`) for [element].
  String? _buildQualifiedName(Element element) {
    final name = element.name;
    if (name == null || name.isEmpty) return null;

    final enclosing = element.enclosingElement;
    if (enclosing is InterfaceElement) {
      final parentName = enclosing.name;
      if (parentName != null && parentName.isNotEmpty) {
        return '$parentName.$name';
      }
    } else if (enclosing is ExtensionElement) {
      final parentName = enclosing.name;
      if (parentName != null && parentName.isNotEmpty) {
        return '$parentName.$name';
      }
    }

    return name;
  }
}
