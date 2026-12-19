part of 'contract_generator.dart';

/// The steps of [_ClassWriter] that write the read and the data of each field.
extension _FieldReads on _ClassWriter {
  /// Gives the text that makes a set of the list that the reader gives, if the field is in [_sets].
  String _toSet(String? name) {
    if (!_sets.contains(name)) return '';
    final field = type.fields.firstWhere((field) => field.name == name);
    return field.type.nullabilitySuffix == .question ? '?.toSet()' : '.toSet()';
  }

  /// Gives the entry of the [field] in the map of the Data. A `Patch` field gives no key if it is absent.
  String _entry(FieldElement field) {
    final key = _key(field);
    final patch = _patchValue(field.type);
    if (patch == null) return '${dartLiteral(key)}: ${_data(field)},';
    final data = rules.dataOf(types.promoteToNonNull(patch), 'item') ?? 'item';
    final toData = switch ((data, patch.nullabilitySuffix == .question)) {
      ('item', _) => '',
      (_, true) => ', toData: (item) => item == null ? null : $data',
      (_, false) => ', toData: (item) => $data',
    };
    return "...value.${field.name ?? ''}.entry(${dartLiteral(key)}$toData),";
  }

  /// Gives a call of `together` for each `@Together` annotation of the class, with the keys of its fields.
  List<String> _together(List<FieldElement> fields) {
    final byName = {for (final field in fields) field.name: field};
    final values = [
      for (final annotation in type.metadata.annotations)
        if (annotation.computeConstantValue() case final value? when _cadenceName(value) == 'Together') value,
    ];
    if (values.isNotEmpty && kind != .incomingBody && kind != .variant) {
      _error('`@Together` needs an `@IncomingBody` class or a variant of an incoming union.');
      return const [];
    }
    return [
      for (final value in values)
        if (_groupKeys(value, byName) case final keys?) '\$reader.together(const [${keys.join(', ')}]);',
    ];
  }

  /// Gives the keys of the fields of the group [value] as Dart texts, or `null` if a name is not a field.
  List<String>? _groupKeys(DartObject value, Map<String?, FieldElement> byName) {
    final names = [
      for (final item in value.getField('fields')?.toListValue() ?? const <DartObject>[]) ?item.toStringValue(),
    ];
    final unknown = [
      for (final name in names)
        if (!byName.containsKey(name)) name,
    ];
    if (unknown.isNotEmpty || names.length < 2) {
      _error('`@Together` needs two or more fields of the class. These names are not fields: ${unknown.join(', ')}.');
      return null;
    }
    return [
      for (final name in names)
        if (byName[name] case final field?) dartLiteral(_key(field)),
    ];
  }

  /// Gives the expression that makes the Data of the [field] of `value`.
  String _data(FieldElement field) {
    final valueType = types.promoteToNonNull(field.type);
    final data = rules.dataOf(valueType, 'value.${field.displayName}');
    final access = 'value.${field.displayName}';
    if (field.type.nullabilitySuffix != .question || data == access) return data!;
    if (data!.startsWith('$access.')) return '$access?.${data.substring(access.length + 1)}';
    return 'value.${field.displayName} == null ? null : ${rules.dataOf(valueType, 'value.${field.displayName}!') ?? 'null'}';
  }

  String _key(FieldElement field) {
    final wireKey = _annotationsOf(field)['WireKey'];
    return wireKey == null ? (field.name ?? '') : _string(wireKey.$1, 'key');
  }

  /// Gives the line that reads the [field], or `null` if the field has a problem. The text `$reader` is the reader.
  String? _read(FieldElement field) {
    final name = field.name ?? '';
    if (field.metadata.annotations.any((annotation) => annotation.computeConstantValue() == null)) {
      _error('an annotation of the field `$name` is not a valid constant.');
      return null;
    }
    final annotations = _annotationsOf(field);
    final patch = _patchValue(field.type);
    final nullable = patch == null && field.type.nullabilitySuffix == .question;
    final valueType = types.promoteToNonNull(patch ?? field.type);
    final base = _baseRule(annotations, valueType, name: name, patched: patch != null);
    if (base == null) return null;
    final rule = _wrapRule(field, annotations, base);
    _checkPresence(annotations, name, nullable: nullable);
    if (kind == .incomingRequest && patch == null) return _requestRead(annotations, field, rule, nullable: nullable);
    if (patch != null) return _patchRead(field, annotations, (rule: rule, patch: patch));
    return _plainRead(field, annotations, rule, nullable: nullable);
  }

  /// Whether the class reads an incoming value.
  bool get _incoming => kind == .incomingBody || kind == .incomingRequest || kind == .variant || kind == .issue;

  /// Gives the rule of the field [name] of the type [valueType], before the wrappers. If it has a problem, gives `null`.
  ///
  /// The [patched] value is `true` if the field is a `Patch`.
  String? _baseRule(
    Map<String, (DartObject, String)> annotations,
    DartType valueType, {
    required String name,
    required bool patched,
  }) {
    if (TypeRules.hasNestedSet(valueType) || (patched && TypeRules.isSet(valueType))) {
      _error('the field `$name` has a `Set` inside another type. The generator makes only a field of the type `Set`.');
      return null;
    }
    final rule = _declaredOrInferred(annotations, valueType, name);
    if (rule == null) return null;
    if (TypeRules.isSet(valueType)) _sets.add(name);
    if (kind != .incomingRequest && rules.dataOf(valueType, 'value') == null) {
      _error('the field `$name` has the type `${valueType.getDisplayString()}`. The generator cannot make its Data.');
      return null;
    }
    return rule;
  }

  /// Gives the rule of the `@Rule` of the field [name], or else the rule of its type. If none fits, gives `null`.
  String? _declaredOrInferred(Map<String, (DartObject, String)> annotations, DartType valueType, String name) {
    if (annotations['Rule'] case final declared?) return _ruleFits(declared.$1, valueType, name) ? declared.$2 : null;
    final csv = annotations['Query']?.$1.getField('csv')?.toBoolValue() ?? false;
    final inferred = rules.ruleOf(valueType, csv: csv);
    if (inferred == null) {
      _error('the generator finds no rule for the type `${valueType.getDisplayString()}` of `$name`. Add a `@Rule`.');
    }
    return inferred;
  }

  /// Puts the [rule] in the wrappers of the annotations of the [field]: sensitive, deprecated and described.
  String _wrapRule(FieldElement field, Map<String, (DartObject, String)> annotations, String rule) {
    var wrapped = rule;
    if (annotations.containsKey('Sensitive')) wrapped = 'SensitiveField($wrapped)';
    if (field.metadata.hasDeprecated) wrapped = 'DeprecatedField($wrapped)';
    if (_documentation(field) case final text?) wrapped = 'Described($wrapped, ${dartLiteral(text)})';
    return _constant(wrapped);
  }

  /// Reports an error if `@Present()` or `@Default` of the field [name] is not correct for the class.
  void _checkPresence(Map<String, (DartObject, String)> annotations, String name, {required bool nullable}) {
    if (annotations.containsKey('Present') && (!_incoming || !nullable)) {
      _error('`@Present()` on `$name` needs an incoming field of a nullable type.');
    }
    if (annotations.containsKey('Default') && kind == .outgoing) {
      _error('`@Default` on `$name`: an outgoing contract has each key.');
    }
  }

  /// Gives the line that reads the `Patch` [field] with the rule of the [read], or `null` if the field has a problem.
  String? _patchRead(
    FieldElement field,
    Map<String, (DartObject, String)> annotations,
    ({String rule, DartType patch}) read,
  ) {
    final name = field.name ?? '';
    if (kind != .incomingBody && kind != .variant) {
      _error('the `Patch` field `$name` needs an `@IncomingBody` class or a variant of an incoming union.');
      return null;
    }
    if (field.type.nullabilitySuffix == .question ||
        annotations.containsKey('Default') ||
        annotations.containsKey('Present')) {
      _error('the `Patch` field `$name` must not be nullable, and must not have `@Default` or `@Present()`.');
      return null;
    }
    final clearable = read.patch.nullabilitySuffix == .question ? ', clearable: true' : '';
    return 'final $name = \$reader.patch(${dartLiteral(_key(field))}, ${read.rule}$clearable);';
  }

  /// Gives the line that reads the [field] with the [rule]: required, nullable, optional, or with a default.
  String _plainRead(
    FieldElement field,
    Map<String, (DartObject, String)> annotations,
    String rule, {
    required bool nullable,
  }) {
    final name = field.name ?? '';
    final key = dartLiteral(_key(field));
    final method = switch ((annotations['Default'], nullable)) {
      (final fallback?, _) => 'withDefault($key, $rule, ${_fallback(name, fallback.$2)})',
      (null, false) => 'required($key, $rule)',
      (null, true) when annotations.containsKey('Present') || !_incoming => 'nullable($key, $rule)',
      (null, true) => 'optional($key, $rule)',
    };
    return 'final $name = \$reader.$method;';
  }

  /// Gives the source of the `@Default` value of the field [name]. For a set, the value is a list.
  String _fallback(String name, String source) =>
      _sets.contains(name) ? '${_constant(source)}.toList()' : _constant(source);

  /// Gives the line that reads a field of an incoming request from its part of the request.
  String? _requestRead(
    Map<String, (DartObject, String)> annotations,
    FieldElement field,
    String rule, {
    required bool nullable,
  }) {
    final name = field.name ?? '';
    final sources = _sourcesOf(annotations);
    if (sources.length != 1) {
      _error('the field `$name` needs one of `@Path`, `@Query`, `@Header`, `@CookieParam` or `@Body`.');
      return null;
    }
    final (source, (value, _)) = sources.single;
    final parameter = source == 'Body' ? '' : "${dartLiteral(_string(value, 'name'))}, ";
    final fallback = annotations['Default'];
    final defaultValue = fallback == null ? '' : ', ${_fallback(name, fallback.$2)}';
    final method = _requestMethod(source, hasDefault: fallback != null, nullable: nullable);
    if (method == null) {
      _error('the field `$name` of `@$source` has a type or a `@Default` that the request reader does not accept.');
      return null;
    }
    return 'final $name = \$reader.$method($parameter$rule$defaultValue);';
  }

  /// Gives `true` if the rule of [rule] gives a value of the type [valueType].
  ///
  /// A rule that gives a `List<E>` also fits a field of the type `Set<E>`, because the reader makes the set.
  bool _ruleFits(DartObject rule, DartType valueType, String name) {
    final output = _outputOf(rule);
    if (output != null && (_listForSet(output, valueType) || types.isAssignableTo(output, valueType))) return true;
    _error(
      'the `@Rule` of `$name` gives `${output ?? 'nothing'}`, but the field has the type `${valueType.getDisplayString()}`.',
    );
    return false;
  }

  /// Gives `true` if the [output] is a `List<E>` and the [valueType] is a `Set<E>`.
  bool _listForSet(DartType output, DartType valueType) =>
      output is InterfaceType &&
      output.isDartCoreList &&
      valueType is InterfaceType &&
      valueType.isDartCoreSet &&
      types.isAssignableTo(output.typeArguments.single, valueType.typeArguments.single);
}

/// Gives the value type of a field of the type `Patch<T>` of `cadence_contract`, or `null` for another type.
///
/// A nullable value type, for example `Patch<String?>`, marks a field that a client can clear with `null`.
DartType? _patchValue(DartType type) => switch (type) {
  InterfaceType(:final element, typeArguments: [final value])
      when element.name == 'Patch' && element.library.uri.toString().startsWith('package:cadence_contract/') =>
    value,
  _ => null,
};

/// Gives the text of the dartdoc comment of [field], or `null` if it has no comment.
///
/// The lines of a paragraph join with a space, and the paragraphs join with an empty line.
String? _documentation(FieldElement field) {
  final comment = field.documentationComment;
  if (comment == null) return null;
  final paragraphs = _commentLines(comment).join('\n').split(RegExp(r'\n\s*\n'));
  final text = paragraphs.map((paragraph) => paragraph.split('\n').join(' ').trim()).join('\n\n').trim();
  return text.isEmpty ? null : text;
}

/// Gives the lines of the dartdoc [comment] without its markers: `///`, or `/**`, `*` and `*/`.
List<String> _commentLines(String comment) {
  final block = comment.startsWith('/**');
  final text = block ? comment.replaceFirst('/**', '').replaceFirst(RegExp(r'\*/\s*$'), '') : comment;
  final marker = RegExp(block ? r'^\*\s?' : r'^///\s?');
  return [for (final line in text.split('\n')) line.trim().replaceFirst(marker, '').trim()];
}

/// Gives each annotation of the [annotations] that tells the part of the request, with its name.
List<(String, (DartObject, String))> _sourcesOf(Map<String, (DartObject, String)> annotations) => [
  for (final source in const ['Path', 'Query', 'Header', 'CookieParam', 'Body'])
    if (annotations[source] case final annotation?) (source, annotation),
];

/// Gives the method of the request reader for a field of the [source], or `null` if no method fits.
String? _requestMethod(String source, {required bool hasDefault, required bool nullable}) =>
    switch ((source, hasDefault, nullable)) {
      ('Path', false, false) => 'path',
      ('Query', true, _) => 'queryOr',
      ('Query', false, true) => 'query',
      ('Header', false, true) => 'header',
      ('CookieParam', false, true) => 'cookie',
      ('Body', true, _) => 'bodyOr',
      ('Body', false, false) => 'body',
      _ => null,
    };

/// Gives the type of the value that the [rule] gives: the type argument of its `Schema`, or `null`.
DartType? _outputOf(DartObject rule) {
  final ruleType = rule.getField('rule')?.type;
  if (ruleType is! InterfaceType) return null;
  final schema = [ruleType, ...ruleType.allSupertypes].where((type) => type.element.name == 'Schema').firstOrNull;
  return schema?.typeArguments.single;
}
