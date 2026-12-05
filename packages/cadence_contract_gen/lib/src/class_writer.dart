part of 'contract_generator.dart';

/// The parts of the read function of a contract. The fields are:
///
/// - `reads`: the statements that read each field.
/// - `arguments`: the arguments of the constructor.
/// - `fields`: the fields of the class.
typedef _Shape = ({List<String> reads, List<String> arguments, List<FieldElement> fields});

/// Writes the contract of one class.
final class _ClassWriter {
  _ClassWriter(this.types, this.rules, this.errors, {required this.type, required this.kind});

  final ClassElement type;
  final _Kind kind;
  final TypeSystem types;
  final TypeRules rules;
  final List<String> errors;

  /// The names of the fields of type `Set` whose rule the generator found. The rule gives a list.
  final Set<String> _sets = {};

  late final String className = type.name ?? '';
  late final Map<String, (DartObject, String)> classAnnotations = _annotationsOf(type);

  void _error(String message) => errors.add('$className: $message');

  String? write() {
    final fields = [
      for (final field in type.fields)
        if (!field.isStatic && field.isOriginDeclaration) field,
    ];
    final constructor = type.unnamedConstructor;
    if (constructor == null) {
      _error('the class has no unnamed constructor.');
      return null;
    }
    _checkParameters(fields, constructor);
    final reads = [for (final field in fields) ?_read(field)];
    final groups = _together(fields);
    if (kind == .incomingRequest) _checkBody(fields);
    if (reads.length != fields.length) return null;
    final shape = (reads: reads, arguments: _arguments(constructor), fields: fields);
    if (kind == .issue) return _issue(shape);
    final contract = _contractOf(shape, groups);
    if (contract == null || kind == .union) return contract;
    return '$contract\n${_members(fields, constructor)}';
  }

  /// Reports an error for each parameter of the [constructor] that is not one of the [fields].
  void _checkParameters(List<FieldElement> fields, ConstructorElement constructor) {
    final names = {for (final field in fields) field.name};
    for (final parameter in constructor.formalParameters) {
      if (!names.contains(parameter.name)) {
        _error('the constructor parameter `${parameter.displayName}` is not a field.');
      }
    }
  }

  /// Gives the arguments of the [constructor] in the function that reads the class: the value of each field.
  List<String> _arguments(ConstructorElement constructor) => [
    for (final parameter in constructor.formalParameters)
      '${parameter.isNamed ? '${parameter.displayName}: ' : ''}${parameter.displayName}.value${_toSet(parameter.name)}',
  ];

  /// The annotation of the class that gives its kind. The generator reads a class only if it has this annotation.
  DartObject get _classAnnotation => classAnnotations[kind.annotation]!.$1;

  /// Gives the contract of the class of the [shape] for its kind, or `null` if it has a problem.
  ///
  /// The [groups] are the fields that must be present together.
  String? _contractOf(_Shape shape, List<String> groups) {
    final contractName = _string(_classAnnotation, 'name');
    return switch (kind) {
      .incomingRequest => _request(contractName, shape),
      .union => _union(),
      .incomingBody || .outgoing || .row || .variant || .issue => _object(contractName, _grouped(groups, shape)),
    };
  }

  /// Writes the mixin `_$<Name>Members` with `==`, `hashCode`, `toString` and `copyWith` of the class.
  ///
  /// The class uses the members if it mixes in the mixin. The `==` and the `hashCode` compare the items of a
  /// collection with `ValueEquality`. The `toString` does not show the value of a field with `@Sensitive()`.
  String _members(List<FieldElement> fields, ConstructorElement constructor) {
    final equal = ['other is $className', for (final field in fields) _equalOf(field)];
    final hashes = [
      for (final field in fields) _isCollection(field) ? 'ValueEquality.hash(${_own(field)})' : _own(field),
    ];
    final texts = [for (final field in fields) _textOf(field)];
    final (named, copy) = _copyWith(fields, constructor);
    return _fill(_membersText, {
      'equal': equal.join(' && '),
      'hash': fields.isEmpty ? '($className).hashCode' : 'Object.hashAll([${hashes.join(', ')}])',
      'texts': texts.join(', '),
      'named': named,
      'copy': copy,
      'value': _value,
      'className': className,
    });
  }

  /// Gives the type of the [field] as source.
  String _typeOf(FieldElement field) => field.type.getDisplayString();

  /// Gives whether the type of the [field] is nullable.
  bool _isNullable(FieldElement field) => field.type.nullabilitySuffix == .question;

  /// Gives whether the [field] is a list, a set or a map. A `Uint8List` is a list too.
  bool _isCollection(FieldElement field) => switch (types.promoteToNonNull(field.type)) {
    final InterfaceType type => [
      type,
      ...type.allSupertypes,
    ].any((type) => type.isDartCoreList || type.isDartCoreSet || type.isDartCoreMap),
    _ => false,
  };

  /// Gives the expression of the value of the [field] in the mixin.
  String _own(FieldElement field) => '$_value.${field.displayName}';

  /// Gives the condition of `==` for the [field]. A collection compares its items with `ValueEquality`.
  String _equalOf(FieldElement field) => _isCollection(field)
      ? 'ValueEquality.equals(other.${field.displayName}, ${_own(field)})'
      : 'other.${field.displayName} == ${_own(field)}';

  /// Gives the text of the [field] in `toString`. A field with `@Sensitive()` shows no value.
  String _textOf(FieldElement field) => _annotationsOf(field).containsKey('Sensitive')
      ? '${field.displayName}: <redacted>'
      : '${field.displayName}: \${${_own(field)}}';

  /// Gives the named parameters of `copyWith`, and the expression that makes the copy with the [constructor].
  (String, String) _copyWith(List<FieldElement> fields, ConstructorElement constructor) {
    final byName = {for (final field in fields) field.name: field};
    final parameters = [
      for (final field in fields)
        _isNullable(field) ? 'Object? ${field.displayName} = $_keep,' : '${_typeOf(field)}? ${field.displayName},',
    ];
    final values = [
      for (final parameter in constructor.formalParameters)
        if (byName[parameter.name] case final field?)
          '${parameter.isNamed ? '${parameter.displayName}: ' : ''}${_copied(field, _typeOf(field), _isNullable(field))},',
    ];
    return (
      parameters.isEmpty ? '' : '{${parameters.join(' ')}}',
      '${values.isEmpty && constructor.isConst ? 'const ' : ''}$className(${values.join(' ')})',
    );
  }

  /// Gives the value of the [field] in `copyWith`: the parameter, or the value of the field.
  String _copied(FieldElement field, String type, bool nullable) => nullable
      ? 'identical(${field.displayName}, $_keep) ? $_value.${field.displayName} : ${field.displayName} as $type'
      : '${field.displayName} ?? $_value.${field.displayName}';
}
