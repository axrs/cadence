part of 'contract_generator.dart';

/// The steps of [_ClassWriter] that write the contract of a sealed union and its variants.
extension _UnionWriter on _ClassWriter {
  /// Writes the contract of a `sealed` class with `@UnionContract`, and the functions of each variant.
  String? _union() {
    if (!type.isSealed) {
      _error('a class with `@UnionContract` must be `sealed`.');
      return null;
    }
    final annotation = classAnnotations['UnionContract']!;
    final discriminator = _string(annotation.$1, 'discriminator');
    final union = (variants: <String, ClassElement>{}, parts: <String>[], cases: <String>[]);
    for (final subclass in type.library.classes) {
      if (subclass.supertype?.element == type) _addCase(subclass, discriminator, union);
    }
    if (union.variants.isEmpty) _error('a union needs a subclass with `@Variant`.');
    return _fill(_unionText, {
      'className': className,
      'discriminator': dartLiteral(discriminator),
      'variantRules': _variantRules(union.variants),
      'options': _unionOptions(annotation.$2),
      'cases': union.cases.join('\n'),
      'parts': union.parts.join('\n'),
    });
  }

  /// Gives the rule of each of the [variants], by its type.
  String _variantRules(Map<String, ClassElement> variants) => [
    for (final MapEntry(:key, :value) in variants.entries)
      '${dartLiteral(key)}: ObjectRule<$className>(_\$${value.displayName}Read),',
  ].join('\n');

  /// Adds the case of the [subclass] to the [union]. A subclass with `@Variant` also adds its variant and its part.
  void _addCase(ClassElement subclass, String discriminator, _Union union) {
    final variant = _annotationsOf(subclass)['Variant'];
    final name = subclass.name ?? '';
    if (variant == null) {
      if (!subclass.methods.any((method) => method.name == 'toData') &&
          !type.methods.any((method) => method.name == 'toData')) {
        _error('the subclass `$name` has no `@Variant`, so it needs a method `toData`.');
      }
      union.cases.add('final $name variant => variant.toData(),');
      return;
    }
    final value = _string(variant.$1, 'type');
    union.variants[value] = subclass;
    final written = _ClassWriter(types, rules, errors, type: subclass, kind: .variant).write();
    if (written != null) union.parts.add(written);
    union.cases.add(
      'final $name variant => {${dartLiteral(discriminator)}: ${dartLiteral(value)}, ..._\$${name}ToData(variant)},',
    );
  }

  String _string(DartObject value, String field) => value.getField(field)?.toStringValue() ?? '';
}

/// Gives the named arguments of the `@UnionContract` in its [source], except the discriminator.
String _unionOptions(String source) => [
  for (final MapEntry(:key, :value) in _namedArguments(source).entries)
    if (key != 'discriminator') ', $key: $value',
].join();
