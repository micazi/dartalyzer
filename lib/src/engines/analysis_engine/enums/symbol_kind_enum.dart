/// Classification of Dart declarations recognized by Dartalyzer.
enum SymbolKind {
  class_('class'),
  mixin_('mixin'),
  enum_('enum'),
  extension_('extension'),
  extensionType_('extension_type'),
  typedef_('typedef'),
  function_('function'),
  method_('method'),
  constructor_('constructor'),
  field_('field'),
  getter_('getter'),
  setter_('setter'),
  enumConstant_('enum_constant'),
  topLevelVariable_('top_level_variable');

  final String label;
  const SymbolKind(this.label);

  static SymbolKind fromLabel(String label) {
    return SymbolKind.values.firstWhere(
      (k) => k.label == label,
      orElse: () => throw ArgumentError('Unknown SymbolKind label: $label'),
    );
  }
}
