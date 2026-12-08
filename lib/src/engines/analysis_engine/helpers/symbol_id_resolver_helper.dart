import 'dart:io';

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
    Element target = element.baseElement.nonSynthetic;
    // Implicit default constructors and primary unnamed constructors are not
    // emitted as separate `<Type>.new` symbols by SymbolVisitor.
    if (target is ConstructorElement &&
        (target.isOriginImplicitDefault ||
            (target.isPrimary && target.name == 'new'))) {
      target = target.enclosingElement;
    }
    if (!_isResolvableSymbolElement(target)) return null;

    // Determine package name and relative file path
    final uri = target.firstFragment.libraryFragment?.source.uri;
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
      if (projectRoot.isNotEmpty && p.isWithin(projectRoot, absolutePath)) {
        pkg = projectName;
        filePath = p
            .relative(absolutePath, from: projectRoot)
            .replaceAll(r'\', '/');
      } else if (projectRoot.isNotEmpty) {
        final resolvedRoot = _resolveDirSymlinkSafe(projectRoot);
        final resolvedAbs = _resolveFileSymlinkSafe(absolutePath);
        if (p.isWithin(resolvedRoot, resolvedAbs)) {
          pkg = projectName;
          filePath = p
              .relative(resolvedAbs, from: resolvedRoot)
              .replaceAll(r'\', '/');
        } else {
          pkg = 'external';
          filePath = absolutePath.replaceAll(r'\', '/');
        }
      } else {
        pkg = 'external';
        filePath = absolutePath.replaceAll(r'\', '/');
      }
    } else {
      pkg = uri.scheme;
      filePath = uri.path;
    }

    final qualifiedName = _buildQualifiedName(target);
    if (qualifiedName == null) return null;

    return SymbolId(
      packageName: pkg,
      filePath: filePath,
      qualifiedName: qualifiedName,
    );
  }

  static bool _isResolvableSymbolElement(Element element) {
    return element is InterfaceElement ||
        element is ExtensionElement ||
        element is TypeAliasElement ||
        element is TopLevelFunctionElement ||
        element is TopLevelVariableElement ||
        element is MethodElement ||
        element is FieldElement ||
        element is PropertyAccessorElement ||
        element is ConstructorElement;
  }

  static String _resolveDirSymlinkSafe(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } catch (_) {
      return p.normalize(path);
    }
  }

  static String _resolveFileSymlinkSafe(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } catch (_) {
      return p.normalize(path);
    }
  }

  /// Builds the qualified name (e.g. `ClassName.methodName`) for [element].
  String? _buildQualifiedName(Element element) {
    var name = element.name;
    if (name == null || name.isEmpty) return null;

    if (element is SetterElement && name.endsWith('=')) {
      name = name.substring(0, name.length - 1);
      if (name.isEmpty) return null;
    }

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
      return 'UnnamedExtension.$name';
    }

    return name;
  }
}
