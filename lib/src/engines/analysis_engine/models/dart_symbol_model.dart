import '../enums/symbol_kind_enum.dart';
import 'source_span_model.dart';
import 'symbol_id_model.dart';

/// Represents a declared Dart symbol (class, method, function, field, enum, etc.).
final class DartalyzerSymbol {
  /// The canonical, globally unique identifier for this symbol.
  final SymbolId id;

  /// The unqualified identifier name of the symbol (e.g. `login`, `User`).
  final String name;

  /// The syntactic/semantic kind of this declaration.
  final SymbolKind kind;

  /// The project-relative path of the file where this symbol is declared.
  final String relativePath;

  /// The precise source coordinates of this symbol.
  final SourceSpan location;

  /// The cleaned doc comment text (without `///`), or null if undocumented.
  final String? docComment;

  /// Metadata annotations decorating this symbol (e.g. `@override`, `@deprecated`).
  final List<String> annotations;

  /// Whether this symbol is public (does not start with `_`).
  final bool isPublic;

  /// Whether this member is static.
  final bool isStatic;

  /// Whether this class or method is abstract.
  final bool isAbstract;

  /// Whether this declaration is const.
  final bool isConst;

  /// Whether this variable or field is final.
  final bool isFinal;

  /// Normalized type signature or header (e.g., `Future<void> login(String email)`).
  final String? typeSignature;

  /// Return type string for functions/methods/getters, or declared type for fields/variables.
  final String? returnType;

  /// Generic type parameters (e.g. `['T', 'R extends Object']`).
  final List<String> typeParameters;

  /// Parameter names or signatures for functions/methods/constructors.
  final List<String> parameters;

  /// The canonical ID of the enclosing symbol, if any (e.g. parent class for a method).
  final SymbolId? parentId;

  const DartalyzerSymbol({
    required this.id,
    required this.name,
    required this.kind,
    required this.relativePath,
    required this.location,
    this.docComment,
    this.annotations = const [],
    required this.isPublic,
    this.isStatic = false,
    this.isAbstract = false,
    this.isConst = false,
    this.isFinal = false,
    this.typeSignature,
    this.returnType,
    this.typeParameters = const [],
    this.parameters = const [],
    this.parentId,
  });

  Map<String, dynamic> toJson() => {
    'id': id.toJson(),
    'name': name,
    'kind': kind.label,
    'relative_path': relativePath,
    'location': location.toJson(),
    if (docComment != null) 'doc_comment': docComment,
    if (annotations.isNotEmpty) 'annotations': annotations,
    'is_public': isPublic,
    'is_static': isStatic,
    'is_abstract': isAbstract,
    'is_const': isConst,
    'is_final': isFinal,
    if (typeSignature != null) 'type_signature': typeSignature,
    if (returnType != null) 'return_type': returnType,
    if (typeParameters.isNotEmpty) 'type_parameters': typeParameters,
    if (parameters.isNotEmpty) 'parameters': parameters,
    if (parentId != null) 'parent_id': parentId!.toJson(),
  };

  factory DartalyzerSymbol.fromJson(Map<String, dynamic> json) =>
      DartalyzerSymbol(
        id: SymbolId.fromJson(json['id'] as String),
        name: json['name'] as String,
        kind: SymbolKind.fromLabel(json['kind'] as String),
        relativePath: json['relative_path'] as String,
        location: SourceSpan.fromJson(json['location'] as Map<String, dynamic>),
        docComment: json['doc_comment'] as String?,
        annotations:
            (json['annotations'] as List<dynamic>?)?.cast<String>() ?? const [],
        isPublic: json['is_public'] as bool,
        isStatic: json['is_static'] as bool? ?? false,
        isAbstract: json['is_abstract'] as bool? ?? false,
        isConst: json['is_const'] as bool? ?? false,
        isFinal: json['is_final'] as bool? ?? false,
        typeSignature: json['type_signature'] as String?,
        returnType: json['return_type'] as String?,
        typeParameters:
            (json['type_parameters'] as List<dynamic>?)?.cast<String>() ??
            const [],
        parameters:
            (json['parameters'] as List<dynamic>?)?.cast<String>() ?? const [],
        parentId: json['parent_id'] != null
            ? SymbolId.fromJson(json['parent_id'] as String)
            : null,
      );

  @override
  String toString() => '$kind ${id.canonicalValue}';
}
