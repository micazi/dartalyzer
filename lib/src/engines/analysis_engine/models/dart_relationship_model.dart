import '../enums/relationship_kind_enum.dart';
import 'source_span_model.dart';
import 'symbol_id_model.dart';

/// Represents a directional relationship between two Dart symbols.
///
/// For example:
/// - Class `A` [RelationshipKind.extends_] Class `B`
/// - Method `A.login` [RelationshipKind.calls_] Function `B.hashPassword`
/// - Class `A` [RelationshipKind.implements_] Interface `B`
final class DartalyzerRelationship {
  /// The origin/source symbol of the relationship.
  final SymbolId fromId;

  /// The target/destination symbol of the relationship.
  final SymbolId toId;

  /// The category of relationship (e.g., extends, implements, calls, overrides).
  final RelationshipKind kind;

  /// The source code coordinates where this relationship occurs, if available.
  final SourceSpan? location;

  /// Optional contextual description or metadata.
  final String? description;

  const DartalyzerRelationship({
    required this.fromId,
    required this.toId,
    required this.kind,
    this.location,
    this.description,
  });

  Map<String, dynamic> toJson() => {
    'from_id': fromId.toJson(),
    'to_id': toId.toJson(),
    'kind': kind.label,
    if (location != null) 'location': location!.toJson(),
    if (description != null) 'description': description,
  };

  factory DartalyzerRelationship.fromJson(Map<String, dynamic> json) =>
      DartalyzerRelationship(
        fromId: SymbolId.fromJson(json['from_id'] as String),
        toId: SymbolId.fromJson(json['to_id'] as String),
        kind: RelationshipKind.fromLabel(json['kind'] as String),
        location: json['location'] != null
            ? SourceSpan.fromJson(json['location'] as Map<String, dynamic>)
            : null,
        description: json['description'] as String?,
      );

  @override
  String toString() =>
      '${fromId.qualifiedName} --${kind.label}--> ${toId.qualifiedName}';
}
