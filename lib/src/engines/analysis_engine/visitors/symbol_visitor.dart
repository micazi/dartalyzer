import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/source/line_info.dart';

import '../enums/relationship_kind_enum.dart';
import '../enums/symbol_kind_enum.dart';
import '../helpers/symbol_id_resolver_helper.dart';
import '../models/dart_relationship_model.dart';
import '../models/dart_symbol_model.dart';
import '../models/source_span_model.dart';
import '../models/symbol_id_model.dart';

/// Visitor that walks a resolved compilation unit and extracts all declared
/// symbols and their structural relationships (enclosure, inheritance, overrides).
final class SymbolVisitor extends GeneralizingAstVisitor<void> {
  final String projectName;
  final String relativePath;
  final LineInfo lineInfo;
  final SymbolIdResolver resolver;

  final List<DartalyzerSymbol> symbols = [];
  final List<DartalyzerRelationship> relationships = [];

  SymbolVisitor({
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

  String? _cleanDoc(Comment? comment) {
    if (comment == null) return null;
    final lines = comment.tokens
        .map((t) => t.lexeme.replaceFirst(RegExp(r'^\s*///?\s?'), ''))
        .toList();
    final doc = lines.join('\n').trim();
    return doc.isEmpty ? null : doc;
  }

  List<String> _extractAnnotations(NodeList<Annotation> metadata) {
    return metadata.map((a) => a.toSource()).toList(growable: false);
  }

  bool _hasOverride(NodeList<Annotation> metadata) {
    return metadata.any((a) => a.name.name == 'override');
  }

  // ─── Class Declaration ─────────────────────────────────────────────

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final name =
        node.declaredFragment?.element.name ?? node.namePart.toSource();
    final classId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: name,
    );

    final typeParams =
        node.declaredFragment?.element.typeParameters
            .map((t) => t.name ?? t.displayName)
            .toList(growable: false) ??
        const [];

    final classSymbol = DartalyzerSymbol(
      id: classId,
      name: name,
      kind: SymbolKind.class_,
      relativePath: relativePath,
      location: _createSpan(node.offset, node.length),
      docComment: _cleanDoc(node.documentationComment),
      annotations: _extractAnnotations(node.metadata),
      isPublic: !name.startsWith('_'),
      isAbstract: node.abstractKeyword != null,
      typeParameters: typeParams,
    );
    symbols.add(classSymbol);

    // Inheritance: extends
    final extendsClause = node.extendsClause;
    if (extendsClause != null) {
      final superElement = extendsClause.superclass.element;
      if (superElement != null) {
        final targetId = resolver.resolveElement(superElement);
        if (targetId != null) {
          relationships.add(
            DartalyzerRelationship(
              fromId: classId,
              toId: targetId,
              kind: RelationshipKind.extends_,
              location: _createSpan(extendsClause.offset, extendsClause.length),
              description:
                  '$name extends ${extendsClause.superclass.toSource()}',
            ),
          );
        }
      }
    }

    // Inheritance: implements
    final implementsClause = node.implementsClause;
    if (implementsClause != null) {
      for (final interfaceType in implementsClause.interfaces) {
        final el = interfaceType.element;
        if (el != null) {
          final targetId = resolver.resolveElement(el);
          if (targetId != null) {
            relationships.add(
              DartalyzerRelationship(
                fromId: classId,
                toId: targetId,
                kind: RelationshipKind.implements_,
                location: _createSpan(
                  interfaceType.offset,
                  interfaceType.length,
                ),
                description: '$name implements ${interfaceType.toSource()}',
              ),
            );
          }
        }
      }
    }

    // Inheritance: with (mixins)
    final withClause = node.withClause;
    if (withClause != null) {
      for (final mixinType in withClause.mixinTypes) {
        final el = mixinType.element;
        if (el != null) {
          final targetId = resolver.resolveElement(el);
          if (targetId != null) {
            relationships.add(
              DartalyzerRelationship(
                fromId: classId,
                toId: targetId,
                kind: RelationshipKind.mixesIn_,
                location: _createSpan(mixinType.offset, mixinType.length),
                description: '$name with ${mixinType.toSource()}',
              ),
            );
          }
        }
      }
    }

    // Class body members
    final body = node.body;
    if (body is BlockClassBody) {
      for (final member in body.members) {
        _visitClassMember(member, classId, name);
      }
    }

    super.visitClassDeclaration(node);
  }

  void _visitClassMember(
    ClassMember member,
    SymbolId parentId,
    String parentName,
  ) {
    if (member is MethodDeclaration) {
      final methodName = member.name.lexeme;
      final memberId = parentId.child(methodName);
      final kind = member.isGetter
          ? SymbolKind.getter_
          : (member.isSetter ? SymbolKind.setter_ : SymbolKind.method_);

      final isAbs =
          member.declaredFragment?.element.isAbstract ??
          (member.body is EmptyFunctionBody && member.externalKeyword == null);

      final methodSymbol = DartalyzerSymbol(
        id: memberId,
        name: methodName,
        kind: kind,
        relativePath: relativePath,
        location: _createSpan(member.offset, member.length),
        docComment: _cleanDoc(member.documentationComment),
        annotations: _extractAnnotations(member.metadata),
        isPublic: !methodName.startsWith('_'),
        isStatic: member.isStatic,
        isAbstract: isAbs,
        typeSignature: member.toSource().split('{').first.trim(),
        returnType: member.returnType?.toSource(),
        parameters:
            member.parameters?.parameters
                .map((p) => p.toSource())
                .toList(growable: false) ??
            const [],
        parentId: parentId,
      );
      symbols.add(methodSymbol);

      relationships.add(
        DartalyzerRelationship(
          fromId: parentId,
          toId: memberId,
          kind: RelationshipKind.contains_,
        ),
      );

      if (_hasOverride(member.metadata)) {
        SymbolId? overriddenTargetId;
        final enclosingEl = member.declaredFragment?.element.enclosingElement;
        if (enclosingEl is InterfaceElement) {
          final candidates = [
            ...enclosingEl.mixins.reversed,
            if (enclosingEl.supertype != null) enclosingEl.supertype!,
            ...enclosingEl.interfaces,
            ...enclosingEl.allSupertypes,
          ];
          for (final supertype in candidates) {
            final superElement = supertype.element;
            final superMember = member.isGetter
                ? superElement.getGetter(methodName)
                : (member.isSetter
                      ? superElement.getSetter(methodName)
                      : superElement.getMethod(methodName));
            if (superMember != null) {
              overriddenTargetId = resolver.resolveElement(superMember);
              if (overriddenTargetId != null) break;
            }
          }
        }
        overriddenTargetId ??= parentId.child(methodName);

        relationships.add(
          DartalyzerRelationship(
            fromId: memberId,
            toId: overriddenTargetId,
            kind: RelationshipKind.overrides_,
            location: _createSpan(member.offset, member.length),
            description:
                '$parentName.$methodName overrides ${overriddenTargetId.qualifiedName}',
          ),
        );
      }
    } else if (member is ConstructorDeclaration) {
      final constructorName = member.name?.lexeme ?? 'new';
      final memberId = parentId.child(constructorName);

      final constructorSymbol = DartalyzerSymbol(
        id: memberId,
        name: constructorName,
        kind: SymbolKind.constructor_,
        relativePath: relativePath,
        location: _createSpan(member.offset, member.length),
        docComment: _cleanDoc(member.documentationComment),
        annotations: _extractAnnotations(member.metadata),
        isPublic: !constructorName.startsWith('_'),
        isConst: member.constKeyword != null,
        parameters: member.parameters.parameters
            .map((p) => p.toSource())
            .toList(growable: false),
        parentId: parentId,
      );
      symbols.add(constructorSymbol);

      relationships.add(
        DartalyzerRelationship(
          fromId: parentId,
          toId: memberId,
          kind: RelationshipKind.contains_,
        ),
      );
    } else if (member is FieldDeclaration) {
      for (final variable in member.fields.variables) {
        final fieldName = variable.name.lexeme;
        final memberId = parentId.child(fieldName);

        final fieldSymbol = DartalyzerSymbol(
          id: memberId,
          name: fieldName,
          kind: SymbolKind.field_,
          relativePath: relativePath,
          location: _createSpan(variable.offset, variable.length),
          docComment: _cleanDoc(member.documentationComment),
          annotations: _extractAnnotations(member.metadata),
          isPublic: !fieldName.startsWith('_'),
          isStatic: member.isStatic,
          isFinal: member.fields.isFinal,
          isConst: member.fields.isConst,
          returnType: member.fields.type?.toSource(),
          parentId: parentId,
        );
        symbols.add(fieldSymbol);

        relationships.add(
          DartalyzerRelationship(
            fromId: parentId,
            toId: memberId,
            kind: RelationshipKind.contains_,
          ),
        );
      }
    }
  }

  // ─── Mixin Declaration ─────────────────────────────────────────────

  @override
  void visitMixinDeclaration(MixinDeclaration node) {
    final name = node.declaredFragment?.element.name ?? node.name.lexeme;
    final mixinId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: name,
    );

    symbols.add(
      DartalyzerSymbol(
        id: mixinId,
        name: name,
        kind: SymbolKind.mixin_,
        relativePath: relativePath,
        location: _createSpan(node.offset, node.length),
        docComment: _cleanDoc(node.documentationComment),
        annotations: _extractAnnotations(node.metadata),
        isPublic: !name.startsWith('_'),
      ),
    );

    final body = node.body;
    if (body is BlockClassBody) {
      for (final member in body.members) {
        _visitClassMember(member, mixinId, name);
      }
    }

    super.visitMixinDeclaration(node);
  }

  // ─── Enum Declaration ──────────────────────────────────────────────

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    final name =
        node.declaredFragment?.element.name ?? node.namePart.toSource();
    final enumId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: name,
    );

    symbols.add(
      DartalyzerSymbol(
        id: enumId,
        name: name,
        kind: SymbolKind.enum_,
        relativePath: relativePath,
        location: _createSpan(node.offset, node.length),
        docComment: _cleanDoc(node.documentationComment),
        annotations: _extractAnnotations(node.metadata),
        isPublic: !name.startsWith('_'),
      ),
    );

    for (final constant in node.body.constants) {
      final constName = constant.name.lexeme;
      final constId = enumId.child(constName);

      symbols.add(
        DartalyzerSymbol(
          id: constId,
          name: constName,
          kind: SymbolKind.enumConstant_,
          relativePath: relativePath,
          location: _createSpan(constant.offset, constant.length),
          docComment: _cleanDoc(constant.documentationComment),
          annotations: _extractAnnotations(constant.metadata),
          isPublic: !constName.startsWith('_'),
          isConst: true,
          parentId: enumId,
        ),
      );

      relationships.add(
        DartalyzerRelationship(
          fromId: enumId,
          toId: constId,
          kind: RelationshipKind.contains_,
        ),
      );
    }

    for (final member in node.body.members) {
      _visitClassMember(member, enumId, name);
    }

    super.visitEnumDeclaration(node);
  }

  // ─── Extension Declaration ─────────────────────────────────────────

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    final name = node.name?.lexeme ?? 'UnnamedExtension';
    final extId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: name,
    );

    symbols.add(
      DartalyzerSymbol(
        id: extId,
        name: name,
        kind: SymbolKind.extension_,
        relativePath: relativePath,
        location: _createSpan(node.offset, node.length),
        docComment: _cleanDoc(node.documentationComment),
        annotations: _extractAnnotations(node.metadata),
        isPublic: !name.startsWith('_'),
        typeSignature: node.toSource().split('{').first.trim(),
      ),
    );

    final body = node.body;
    if (body is BlockClassBody) {
      for (final member in body.members) {
        _visitClassMember(member, extId, name);
      }
    }

    super.visitExtensionDeclaration(node);
  }

  // ─── Extension Type Declaration ────────────────────────────────────

  @override
  void visitExtensionTypeDeclaration(ExtensionTypeDeclaration node) {
    final name =
        node.declaredFragment?.element.name ??
        (node.namePart as dynamic).typeName.lexeme.toString();
    final extTypeId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: name,
    );

    symbols.add(
      DartalyzerSymbol(
        id: extTypeId,
        name: name,
        kind: SymbolKind.extensionType_,
        relativePath: relativePath,
        location: _createSpan(node.offset, node.length),
        docComment: _cleanDoc(node.documentationComment),
        annotations: _extractAnnotations(node.metadata),
        isPublic: !name.startsWith('_'),
        typeSignature: node.toSource().split('{').first.trim(),
      ),
    );

    // Extract representation parameter / primary constructor fields
    final paramsList = node.namePart.childEntities
        .whereType<FormalParameterList>()
        .firstOrNull;
    if (paramsList != null) {
      for (final param in paramsList.parameters) {
        final fieldName = param.name?.lexeme;
        if (fieldName != null) {
          final fieldId = extTypeId.child(fieldName);
          final fieldSymbol = DartalyzerSymbol(
            id: fieldId,
            name: fieldName,
            kind: SymbolKind.field_,
            relativePath: relativePath,
            location: _createSpan(param.offset, param.length),
            isPublic: !fieldName.startsWith('_'),
            typeSignature: param.toSource(),
            parentId: extTypeId,
          );
          symbols.add(fieldSymbol);
          relationships.add(
            DartalyzerRelationship(
              fromId: extTypeId,
              toId: fieldId,
              kind: RelationshipKind.contains_,
            ),
          );
        }
      }
    }

    final body = node.body;
    if (body is BlockClassBody) {
      for (final member in body.members) {
        _visitClassMember(member, extTypeId, name);
      }
    }

    super.visitExtensionTypeDeclaration(node);
  }

  // ─── Top-Level Function Declaration ────────────────────────────────

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    // Only process top-level functions here (methods are visited inside classes)
    if (node.parent is! CompilationUnit) {
      super.visitFunctionDeclaration(node);
      return;
    }

    final name = node.name.lexeme;
    final funcId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: name,
    );

    final kind = node.isGetter
        ? SymbolKind.getter_
        : (node.isSetter ? SymbolKind.setter_ : SymbolKind.function_);

    symbols.add(
      DartalyzerSymbol(
        id: funcId,
        name: name,
        kind: kind,
        relativePath: relativePath,
        location: _createSpan(node.offset, node.length),
        docComment: _cleanDoc(node.documentationComment),
        annotations: _extractAnnotations(node.metadata),
        isPublic: !name.startsWith('_'),
        returnType: node.returnType?.toSource(),
        typeSignature: node.toSource().split('{').first.trim(),
        parameters:
            node.functionExpression.parameters?.parameters
                .map((p) => p.toSource())
                .toList(growable: false) ??
            const [],
      ),
    );

    super.visitFunctionDeclaration(node);
  }

  // ─── Top-Level Variable Declaration ────────────────────────────────

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) {
    for (final variable in node.variables.variables) {
      final name = variable.name.lexeme;
      final varId = SymbolId(
        packageName: projectName,
        filePath: relativePath,
        qualifiedName: name,
      );

      symbols.add(
        DartalyzerSymbol(
          id: varId,
          name: name,
          kind: SymbolKind.topLevelVariable_,
          relativePath: relativePath,
          location: _createSpan(variable.offset, variable.length),
          docComment: _cleanDoc(node.documentationComment),
          annotations: _extractAnnotations(node.metadata),
          isPublic: !name.startsWith('_'),
          isFinal: node.variables.isFinal,
          isConst: node.variables.isConst,
          returnType: node.variables.type?.toSource(),
        ),
      );
    }

    super.visitTopLevelVariableDeclaration(node);
  }

  // ─── Generic Type Alias (Typedef) ──────────────────────────────────

  @override
  void visitGenericTypeAlias(GenericTypeAlias node) {
    final name = node.name.lexeme;
    final aliasId = SymbolId(
      packageName: projectName,
      filePath: relativePath,
      qualifiedName: name,
    );

    symbols.add(
      DartalyzerSymbol(
        id: aliasId,
        name: name,
        kind: SymbolKind.typedef_,
        relativePath: relativePath,
        location: _createSpan(node.offset, node.length),
        docComment: _cleanDoc(node.documentationComment),
        annotations: _extractAnnotations(node.metadata),
        isPublic: !name.startsWith('_'),
        typeSignature: node.toSource(),
      ),
    );

    super.visitGenericTypeAlias(node);
  }
}
