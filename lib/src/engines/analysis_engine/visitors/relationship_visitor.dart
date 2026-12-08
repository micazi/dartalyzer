import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/source/line_info.dart';

import '../enums/relationship_kind_enum.dart';
import '../helpers/symbol_id_resolver_helper.dart';
import '../models/dart_relationship_model.dart';
import '../models/source_span_model.dart';
import '../models/symbol_id_model.dart';

/// Visitor that walks executable bodies, initializers, types, and annotations
/// to discover invocations (calls), instantiations, and semantic references.
final class RelationshipVisitor extends RecursiveAstVisitor<void> {
  final String projectName;
  final String relativePath;
  final LineInfo lineInfo;
  final SymbolIdResolver resolver;

  final List<DartalyzerRelationship> relationships = [];
  final Set<AstNode> _handledNodes = Set<AstNode>.identity();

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

  void _recordRelationship(
    Element? element,
    RelationshipKind kind,
    int offset,
    int length,
    String verb,
  ) {
    final callerId = _currentEnclosingSymbolId;
    if (callerId == null || element == null) return;

    final targetId = resolver.resolveElement(element);
    if (targetId == null || targetId == callerId) return;

    relationships.add(
      DartalyzerRelationship(
        fromId: callerId,
        toId: targetId,
        kind: kind,
        location: _createSpan(offset, length),
        description:
            '${callerId.qualifiedName} $verb ${targetId.qualifiedName}',
      ),
    );
  }

  SimpleIdentifier? _extractTargetIdentifier(Expression expr) {
    if (expr is SimpleIdentifier) return expr;
    if (expr is PrefixedIdentifier) return expr.identifier;
    if (expr is PropertyAccess) return expr.propertyName;
    return null;
  }

  void _recordCompoundAccess({
    required Element? readElement,
    required Element? writeElement,
    required AstNode spanNode,
  }) {
    final callerId = _currentEnclosingSymbolId;
    if (callerId == null) return;

    final resolvedRead = readElement != null
        ? resolver.resolveElement(readElement)
        : null;
    final resolvedWrite = writeElement != null
        ? resolver.resolveElement(writeElement)
        : null;

    final readTarget = (resolvedRead != null && resolvedRead != callerId)
        ? resolvedRead
        : null;
    final writeTarget = (resolvedWrite != null && resolvedWrite != callerId)
        ? resolvedWrite
        : null;

    if (readTarget != null &&
        writeTarget != null &&
        readTarget == writeTarget) {
      relationships.add(
        DartalyzerRelationship(
          fromId: callerId,
          toId: readTarget,
          kind: RelationshipKind.references_,
          location: _createSpan(spanNode.offset, spanNode.length),
          description:
              '${callerId.qualifiedName} reads and writes ${readTarget.qualifiedName}',
        ),
      );
      return;
    }

    if (readTarget != null) {
      relationships.add(
        DartalyzerRelationship(
          fromId: callerId,
          toId: readTarget,
          kind: RelationshipKind.references_,
          location: _createSpan(spanNode.offset, spanNode.length),
          description:
              '${callerId.qualifiedName} reads ${readTarget.qualifiedName}',
        ),
      );
    }

    if (writeTarget != null) {
      relationships.add(
        DartalyzerRelationship(
          fromId: callerId,
          toId: writeTarget,
          kind: RelationshipKind.references_,
          location: _createSpan(spanNode.offset, spanNode.length),
          description:
              '${callerId.qualifiedName} writes ${writeTarget.qualifiedName}',
        ),
      );
    }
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
  void visitEnumConstantDeclaration(EnumConstantDeclaration node) {
    final parentId = _currentEnclosingSymbolId;
    if (parentId == null) {
      super.visitEnumConstantDeclaration(node);
      return;
    }

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = parentId.child(node.name.lexeme);
    super.visitEnumConstantDeclaration(node);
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
  void visitFieldDeclaration(FieldDeclaration node) {
    final parentId = _currentEnclosingSymbolId;
    final variables = node.fields.variables;
    if (parentId == null || variables.isEmpty) {
      super.visitFieldDeclaration(node);
      return;
    }

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = parentId.child(variables.first.name.lexeme);
    node.metadata.accept(this);
    node.fields.type?.accept(this);

    for (final variable in variables) {
      _currentEnclosingSymbolId = parentId.child(variable.name.lexeme);
      variable.initializer?.accept(this);
    }
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    // Nested local functions stay attributed to their enclosing indexed symbol.
    if (node.parent is! CompilationUnit) {
      super.visitFunctionDeclaration(node);
      return;
    }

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

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) {
    final variables = node.variables.variables;
    if (variables.isEmpty) {
      super.visitTopLevelVariableDeclaration(node);
      return;
    }

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: variables.first.name.lexeme,
    );
    node.metadata.accept(this);
    node.variables.type?.accept(this);

    for (final variable in variables) {
      _currentEnclosingSymbolId = SymbolId(
        packageName: projectName,
        filePath: relativePath,
        qualifiedName: variable.name.lexeme,
      );
      variable.initializer?.accept(this);
    }
    _currentEnclosingSymbolId = previous;
  }

  @override
  void visitGenericTypeAlias(GenericTypeAlias node) {
    final aliasId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: node.name.lexeme,
    );

    final previous = _currentEnclosingSymbolId;
    _currentEnclosingSymbolId = aliasId;
    super.visitGenericTypeAlias(node);
    _currentEnclosingSymbolId = previous;
  }

  // ─── Directives & Comments (Skip Noise) ────────────────────────────

  @override
  void visitImportDirective(ImportDirective node) {}

  @override
  void visitExportDirective(ExportDirective node) {}

  @override
  void visitPartDirective(PartDirective node) {}

  @override
  void visitPartOfDirective(PartOfDirective node) {}

  @override
  void visitLibraryDirective(LibraryDirective node) {}

  @override
  void visitComment(Comment node) {}

  // ─── Invocations & References ──────────────────────────────────────

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _handledNodes.add(node.methodName);
    _recordRelationship(
      node.methodName.element,
      RelationshipKind.calls_,
      node.offset,
      node.length,
      'calls',
    );
    super.visitMethodInvocation(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    if (node.element != null) {
      _recordRelationship(
        node.element,
        RelationshipKind.calls_,
        node.offset,
        node.length,
        'calls',
      );
    }
    super.visitFunctionExpressionInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _handledNodes.add(node.constructorName.type);
    if (node.constructorName.name != null) {
      _handledNodes.add(node.constructorName.name!);
    }
    _recordRelationship(
      node.constructorName.element,
      RelationshipKind.instantiates_,
      node.offset,
      node.length,
      'instantiates',
    );
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitConstructorReference(ConstructorReference node) {
    _handledNodes.add(node.constructorName.type);
    if (node.constructorName.name != null) {
      _handledNodes.add(node.constructorName.name!);
    }
    _recordRelationship(
      node.constructorName.element,
      RelationshipKind.references_,
      node.offset,
      node.length,
      'references',
    );
    super.visitConstructorReference(node);
  }

  @override
  void visitSuperConstructorInvocation(SuperConstructorInvocation node) {
    if (node.constructorName != null) {
      _handledNodes.add(node.constructorName!);
    }
    _recordRelationship(
      node.element,
      RelationshipKind.calls_,
      node.offset,
      node.length,
      'calls',
    );
    super.visitSuperConstructorInvocation(node);
  }

  @override
  void visitRedirectingConstructorInvocation(
    RedirectingConstructorInvocation node,
  ) {
    if (node.constructorName != null) {
      _handledNodes.add(node.constructorName!);
    }
    _recordRelationship(
      node.element,
      RelationshipKind.calls_,
      node.offset,
      node.length,
      'calls',
    );
    super.visitRedirectingConstructorInvocation(node);
  }

  @override
  void visitDotShorthandInvocation(DotShorthandInvocation node) {
    _handledNodes.add(node.memberName);
    _recordRelationship(
      node.memberName.element,
      RelationshipKind.calls_,
      node.offset,
      node.length,
      'calls',
    );
    super.visitDotShorthandInvocation(node);
  }

  @override
  void visitDotShorthandConstructorInvocation(
    DotShorthandConstructorInvocation node,
  ) {
    _handledNodes.add(node.constructorName);
    _recordRelationship(
      node.constructorName.element,
      RelationshipKind.instantiates_,
      node.offset,
      node.length,
      'instantiates',
    );
    super.visitDotShorthandConstructorInvocation(node);
  }

  @override
  void visitConstructorFieldInitializer(ConstructorFieldInitializer node) {
    _handledNodes.add(node.fieldName);
    _recordRelationship(
      node.fieldName.element,
      RelationshipKind.references_,
      node.fieldName.offset,
      node.fieldName.length,
      'initializes',
    );
    super.visitConstructorFieldInitializer(node);
  }

  @override
  void visitFieldFormalParameter(FieldFormalParameter node) {
    final paramEl = node.declaredFragment?.element;
    if (paramEl is FieldFormalParameterElement && paramEl.field != null) {
      _recordRelationship(
        paramEl.field,
        RelationshipKind.references_,
        node.name.offset,
        node.name.length,
        'initializes',
      );
    }
    super.visitFieldFormalParameter(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final lhsId = _extractTargetIdentifier(node.leftHandSide);
    if (lhsId != null) {
      _handledNodes.add(lhsId);
    }
    _recordCompoundAccess(
      readElement: node.readElement,
      writeElement: node.writeElement,
      spanNode: lhsId ?? node.leftHandSide,
    );
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    if (node.readElement != null || node.writeElement != null) {
      final opId = _extractTargetIdentifier(node.operand);
      if (opId != null) {
        _handledNodes.add(opId);
      }
      _recordCompoundAccess(
        readElement: node.readElement,
        writeElement: node.writeElement,
        spanNode: opId ?? node,
      );
    }
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    if (node.readElement != null || node.writeElement != null) {
      final opId = _extractTargetIdentifier(node.operand);
      if (opId != null) {
        _handledNodes.add(opId);
      }
      _recordCompoundAccess(
        readElement: node.readElement,
        writeElement: node.writeElement,
        spanNode: opId ?? node,
      );
    }
    super.visitPostfixExpression(node);
  }

  @override
  void visitAnnotation(Annotation node) {
    final nameNode = node.name;
    _handledNodes.add(nameNode);
    if (nameNode is PrefixedIdentifier) {
      _handledNodes.add(nameNode.prefix);
      _handledNodes.add(nameNode.identifier);
    }
    if (node.constructorName != null) {
      _handledNodes.add(node.constructorName!);
    }
    _recordRelationship(
      node.element,
      RelationshipKind.annotatedWith_,
      node.offset,
      node.length,
      'annotated with',
    );
    super.visitAnnotation(node);
  }

  @override
  void visitNamedType(NamedType node) {
    final parent = node.parent;
    final isStructuralClause =
        parent is ExtendsClause ||
        parent is ImplementsClause ||
        parent is WithClause ||
        parent is MixinOnClause ||
        parent is ConstructorName;

    if (!_handledNodes.contains(node) && !isStructuralClause) {
      _recordRelationship(
        node.element,
        RelationshipKind.references_,
        node.offset,
        node.length,
        'references',
      );
    }
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_handledNodes.contains(node) || node.inDeclarationContext()) {
      super.visitSimpleIdentifier(node);
      return;
    }
    if (node.parent is ConstructorName ||
        node.parent is ConstructorDeclaration) {
      super.visitSimpleIdentifier(node);
      return;
    }

    _recordRelationship(
      node.element,
      RelationshipKind.references_,
      node.offset,
      node.length,
      'references',
    );
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitPatternField(PatternField node) {
    if (node.element != null) {
      _recordRelationship(
        node.element,
        RelationshipKind.references_,
        node.offset,
        node.length,
        'references',
      );
    }
    super.visitPatternField(node);
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) {
    if (node.element != null) {
      _recordRelationship(
        node.element,
        RelationshipKind.references_,
        node.offset,
        node.length,
        'writes',
      );
    }
    super.visitAssignedVariablePattern(node);
  }
}
