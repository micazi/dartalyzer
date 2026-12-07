/// The nature of semantic or structural relationships between Dart symbols.
enum RelationshipKind {
  extends_('extends'),
  implements_('implements'),
  mixesIn_('with'),
  contains_('contains'),
  overrides_('overrides'),
  calls_('calls'),
  references_('references'),
  instantiates_('instantiates'),
  returns_('returns'),
  accepts_('accepts'),
  annotatedWith_('annotated_with');

  final String label;
  const RelationshipKind(this.label);

  static RelationshipKind fromLabel(String label) {
    return RelationshipKind.values.firstWhere(
      (k) => k.label == label,
      orElse: () =>
          throw ArgumentError('Unknown RelationshipKind label: $label'),
    );
  }
}
