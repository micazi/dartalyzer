import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import '../enums/relationship_kind_enum.dart';
import '../helpers/symbol_id_resolver_helper.dart';
import '../models/dart_relationship_model.dart';
import '../models/source_span_model.dart';
import '../models/symbol_id_model.dart';

/// Visitor that walks executable bodies (functions, methods) to discover
/// invocations (calls), instantiations, and semantic references between symbols.
final class RelationshipVisitor extends RecursiveAstVisitor<void> {
  final String projectName;
  final String relativePath;
  final LineInfo lineInfo;
  final SymbolIdResolver resolver;

  final List<DartalyzerRelationship> relationships = [];

  SymbolId? _currentEnclosingSymbolId;

  RelationshipVisitor({
    required this.projectName,
    required this.relativePath,
    required this.lineInfo,
    required this.resolver,
  });

  SourceSpan _createSpan(int offset, int length) {
    final start = lineInfo.getLocation(offset);
    final end = lineInfo.getLocation(offset + length);
    return SourceSpan(
      filePath: relativePath,
      startLine: start.lineNumber,
      startColumn: start.columnNumber,
      endLine: end.lineNumber,
      endColumn: end.columnNumber,
      offset: offset,
      length: length,
    );
  }

  // ─── Scope Management ──────────────────────────────────────────────

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final className =
        node.declaredFragment?.element.name ?? node.namePart.toSource();
    final classId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: className,
    );

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = classId;
    super.visitClassDeclaration(node);
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitMixinDeclaration(MixinDeclaration node) {
    final mixinName = node.declaredFragment?.element.name ?? node.name.lexeme;
    final mixinId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: mixinName,
    );

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = mixinId;
    super.visitMixinDeclaration(node);
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    final enumName =
        node.declaredFragment?.element.name ?? node.namePart.toSource();
    final enumId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: enumName,
    );

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = enumId;
    super.visitEnumDeclaration(node);
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    final extName = node.name?.lexeme ?? 'UnnamedExtension';
    final extId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: extName,
    );

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = extId;
    super.visitExtensionDeclaration(node);
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitExtensionTypeDeclaration(ExtensionTypeDeclaration node) {
    final typeName =
        node.declaredFragment?.element.name ??
        (node.namePart as dynamic).typeName.lexeme.toString();
    final typeId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: typeName,
    );

    final implementsClause = node.implementsClause;
    if (implementsClause != null) {
      for (final type in implementsClause.interfaces) {
        final element = type.element;
        if (element != null) {
          final targetId = resolver.resolveElement(element);
          if (targetId != null) {
            relationships.add(
              DartalyzerRelationship(
                fromId: typeId,
                toId: targetId,
                kind: RelationshipKind.implements_,
                location: _createSpan(type.offset, type.length),
              ),
            );
          }
        }
      }
    }

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = typeId;
    super.visitExtensionTypeDeclaration(node);
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final parentId = _currentEnclosingSymbolId;
    final methodName = node.name.lexeme;
    final methodId = parentId != null
        ? parentId.child(methodName)
        : SymbolId(
            packageName: projectName,
            filePath: relativePath,
            qualifiedName: methodName,
          );

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = methodId;
    super.visitMethodDeclaration(node);
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final parentId = _currentEnclosingSymbolId;
    final constructorName = node.name?.lexeme ?? 'new';
    final constructorId = parentId != null
        ? parentId.child(constructorName)
        : SymbolId(
            packageName: projectName,
            filePath: relativePath,
            qualifiedName: constructorName,
          );

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = constructorId;
    super.visitConstructorDeclaration(node);
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final funcName = node.name.lexeme;
    final funcId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: funcName,
    );

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = funcId;
    super.visitFunctionDeclaration(node);
    _currentEnclosingSymbolId = previous;
  }

  // ─── Invocations & References ──────────────────────────────────────

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final callerId = _currentEnclosingSymbolId;
    if (callerId != null) {
      final calleeElement = node.methodName.element;
      if (calleeElement != null) {
        final targetId = resolver.resolveElement(calleeElement);
        if (targetId != null && targetId != callerId) {
          relationships.add(
            DartalyzerRelationship(
              fromId: callerId,
              toId: targetId,
              kind: RelationshipKind.calls_,
              location: _createSpan(node.offset, node.length),
              description:
                  '${callerId.qualifiedName} calls ${targetId.qualifiedName}',
            ),
          );
        }
      }
    }

    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final callerId = _currentEnclosingSymbolId;
    if (callerId != null) {
      final constructorElement = node.constructorName.element;
      if (constructorElement != null) {
        final targetId = resolver.resolveElement(constructorElement);
        if (targetId != null) {
          relationships.add(
            DartalyzerRelationship(
              fromId: callerId,
              toId: targetId,
              kind: RelationshipKind.instantiates_,
              location: _createSpan(node.offset, node.length),
              description:
                  '${callerId.qualifiedName} instantiates ${targetId.qualifiedName}',
            ),
          );
        }
      }
    }

    super.visitInstanceCreationExpression(node);
  }
}
