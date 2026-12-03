/// Writes the contracts of the annotated classes of a library.
library;

import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_system.dart';

import 'dart_literal.dart';
import 'generated_file.dart';
import 'type_rules.dart';

/// The result of the generator for one library.
final class GeneratedContracts {
  const GeneratedContracts._(this.source, this.errors);

  /// The formatted source of the part file, or `null` if there is no source.
  ///
  /// The source is `null` if the library has no annotated class, or if [errors] is not empty.
  final String? source;

  /// Each problem in the annotated classes. The generator writes no source if there is a problem.
  final List<String> errors;
}

/// Writes the part file with the contracts of the annotated classes in [library].
///
/// The part file is a part of the file [partOf], for example `outgoing_product.dart`. This function collects each
/// problem in each class, and does not throw.
GeneratedContracts generateContracts(LibraryElement library, {required String partOf}) {
  final errors = <String>[];
  final rules = _typeRules();
  // The class writers add the wire functions to the rules. Thus write the classes first.
  final parts = [..._classParts(rules, errors, library), ...rules.wireFunctions.values];
  if (errors.isNotEmpty || parts.isEmpty) return GeneratedContracts._(null, errors);
  final formatted = formatGenerated(_contractSource(partOf, _withKeep(parts)), library);
  return GeneratedContracts._(formatted.text, [...errors, ?formatted.error]);
}

/// Gives the rules of the types of the fields: the wire name of a field, and the kinds of class with a schema.
TypeRules _typeRules() => TypeRules(
  (value) => _annotationsOf(value)['WireName']?.$1.getField('name')?.toStringValue(),
  (type) => switch (_kindOf(type)) {
    .incomingBody || .outgoing || .row || .union => true,
    .incomingRequest || .variant || .issue || null => false,
  },
);

/// Gives the source of each class of the [library] with a kind. Adds each problem to [errors].
///
/// A variant has no source of its own: the union writes the functions of each variant.
List<String> _classParts(TypeRules rules, List<String> errors, LibraryElement library) => [
  for (final type in library.classes)
    if (_kindOf(type) case final kind? when kind != .variant)
      ?_ClassWriter(library.typeSystem, rules, errors, type: type, kind: kind).write(),
];

/// Gives the [parts], with the value [_keep] if a part uses it.
List<String> _withKeep(List<String> parts) => [
  ...parts,
  if (parts.any((part) => part.contains(_keep)))
    '/// The default value of a nullable parameter of `copyWith`: keep the value of the field.\n'
        'const Object $_keep = Object();\n',
];

/// Gives the source of the part file of [partOf] with the [parts].
String _contractSource(String partOf, List<String> parts) => [
  generatedHeader,
  '// A class that does not use its members mixin leaves the mixin unused.',
  '// ignore_for_file: unused_element',
  '',
  "part of '$partOf';",
  '',
  ...parts,
].join('\n');

/// The name of the value that tells `copyWith` to keep a nullable field.
const _keep = r'_$keep';

/// The name of the getter of a members mixin that gives the value as its class.
const _value = r'_$value';

/// Puts the value of each placeholder `{{name}}` of the [text] in it, from the [values].
///
/// The function reads the text one time. Thus it does not fill a placeholder in a value again.
String _fill(String text, Map<String, String> values) =>
    text.replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (match) => values[match[1]]!);

/// The case lists of a union: the variants by their type, the parts of the variants, and the cases of `toData`.
typedef _Union = ({Map<String, ClassElement> variants, List<String> parts, List<String> cases});

/// The text of the contract of a union. The method `_union` puts the value of each placeholder `{{name}}` in it.
const _unionText = r'''
/// The contract of the union [{{className}}].
const _${{className}}Contract = Contract<{{className}}>(
  name: '{{className}}',
  schema: Union<{{className}}>({{discriminator}}, {
{{variantRules}}
  }{{options}}),
  toData: _${{className}}ToData,
);

Object? _${{className}}ToData({{className}} value) => switch (value) {
{{cases}}
};

{{parts}}''';

/// The text of an issue kind. The method `_issue` puts the value of each placeholder `{{name}}` in it.
const _issueText = r'''
/// The description of the issue kind [{{className}}]: its code, its status and its `fromParams`.
const _${{className}}Info = IssueInfo<{{className}}>({{code}}, status: {{status}}, fromParams: _${{className}}FromParams);

/// Makes a [{{className}}] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<{{className}}> _${{className}}FromParams(Map<String, Object?> params) =>
    const ObjectRule(_${{className}}Read, strict: false).parse(params);

Checked<{{className}}> _${{className}}Read(ObjectReader {{f}}) {
{{reads}}
  {{build}}
}

/// The members of the issue kind [{{className}}]: `descriptor` and `params`. Only [{{className}}] mixes in this mixin.
base mixin _${{className}}Issue on DomainIssue {
  @override
  IssueInfo<{{className}}> get descriptor => _${{className}}Info;

  @override
{{params}}
}
''';

/// The text of the getter `params` of an issue kind. The method `_paramsOf` puts the value of each placeholder
/// `{{name}}` in it.
const _paramsText = r'''
  Map<String, Object?> get params {
    final value = this as {{className}};
    return {
{{entries}}
    };
  }''';

/// The parts of a request of a client: the path, the query, the headers, the cookies and the body.
typedef _RequestParts = ({
  List<String> path,
  List<String> query,
  List<String> headers,
  List<String> cookies,
  List<String> body,
});

/// The text of the read and the Data of an object. The method `_object` puts the value of each placeholder
/// `{{name}}` in it.
const _objectText = r'''
{{contract}}{{readDoc}}Checked<{{className}}> _${{className}}Read(ObjectReader {{f}}) {
{{reads}}
  {{build}}
}

{{dataType}} _${{className}}ToData({{className}} value) => {
{{data}}
};
''';

/// The text of the contract of an object. The method `_object` puts the value of each placeholder `{{name}}` in it.
const _contractText = r'''
/// The contract `{{contractName}}` of [{{className}}].
const _${{className}}Contract = Contract<{{className}}>(name: {{nameLiteral}}, schema: {{schema}}, toData: _${{className}}ToData);

''';

/// The text of the parts of a request for a client. The method `_toRequest` puts the value of each placeholder
/// `{{name}}` in it.
const _toRequestText = r'''

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _${{className}}ToRequest({{className}} value) => {{const}}ClientRequestParts({{parts}});
''';

/// The text of the mixin of the members of a class. The method `_members` puts the value of each placeholder
/// `{{name}}` in it.
const _membersText = r'''
/// The members of [{{className}}]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _${{className}}Members {
  /// The value as a [{{className}}]. Only [{{className}}] mixes in this mixin.
  {{className}} get {{value}} => this as {{className}};

  @override
  bool operator ==(Object other) => identical(this, other) || {{equal}};

  @override
  int get hashCode => {{hash}};

  @override
  String toString() => '{{className}}({{texts}})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  {{className}} copyWith({{named}}) => {{copy}};
}
''';

/// The kinds of contract that the generator writes.
enum _Kind {
  incomingRequest('IncomingRequest'),
  incomingBody('IncomingBody'),
  outgoing('OutgoingContract'),
  row('RowContract'),
  union('UnionContract'),
  variant('Variant'),
  issue('IssueCode');

  const _Kind(this.annotation);

  final String annotation;
}

_Kind? _kindOf(ClassElement type) {
  for (final annotation in type.metadata.annotations) {
    final name = _cadenceName(annotation.computeConstantValue());
    for (final kind in _Kind.values) {
      if (kind.annotation == name) return kind;
    }
  }
  return null;
}

/// Gives the name of the class of [value], if the class is in `cadence_contract`.
String? _cadenceName(DartObject? value) {
  final element = value?.type?.element;
  final library = element?.library?.uri.toString();
  if (library == null || !library.startsWith('package:cadence_contract/')) return null;
  return element?.name;
}

/// The annotations of `cadence_contract` on one element, by name, with the value and the source of each.
Map<String, (DartObject, String)> _annotationsOf(Element element) => {
  for (final annotation in element.metadata.annotations)
    if (annotation.computeConstantValue() case final value?)
      ?_cadenceName(value): (value, _argument(annotation.toSource())),
};

/// Gives the source of the arguments of the annotation [source], for example `ProductRules.name` of
/// `@Rule(ProductRules.name)`.
String _argument(String source) {
  final start = source.indexOf('(');
  return start < 0 ? '' : source.substring(start + 1, source.lastIndexOf(')')).trim();
}

/// Adds `const` before a constructor call or a collection literal, so that the value in a function body is `const`.
///
/// The rule of a nested contract, for example `Many(IncomingLine.contract.schema)`, cannot be `const`.
String _constant(String source) {
  if (source.contains('.contract.')) return source;
  final constructor = RegExp(r'^([A-Za-z_$][\w$]*\.)?[A-Z][\w$]*(\.[A-Za-z_$][\w$]*)?(<.*>)?\(').hasMatch(source);
  final literal = RegExp(r'^(<.*>)?[\[{]').hasMatch(source);
  return constructor || literal ? 'const $source' : source;
}

/// Gives the named arguments of the arguments [source] of an annotation, by name.
///
/// The function splits the text at each comma that is not in brackets, parentheses, braces or a string.
Map<String, String> _namedArguments(String source) => {
  for (final argument in _splitArguments(source).map((argument) => argument.trim()))
    if (RegExp(r'^([A-Za-z_$][\w$]*)\s*:\s*([\s\S]*)$').firstMatch(argument) case final match?) match[1]!: match[2]!,
};

/// Gives the arguments of the [source], split at each comma that is not in brackets, parentheses, braces or a
/// string.
List<String> _splitArguments(String source) {
  final arguments = <String>[];
  var depth = 0;
  var start = 0;
  String? quote;
  for (var i = 0; i < source.length; i++) {
    final char = source[i];
    if (quote != null) {
      if (char == quote && source[i - 1] != '\\') quote = null;
    } else if (char == "'" || char == '"') {
      quote = char;
    } else if (char == ',' && depth == 0) {
      arguments.add(source.substring(start, i));
      start = i + 1;
    } else {
      depth += _depthChange(source, i);
    }
  }
  return [...arguments, source.substring(start)];
}

/// Gives the change of the depth of the brackets at the index [i] of the [source]: 1, -1 or 0.
///
/// The `>` of an arrow `=>` does not close a bracket.
int _depthChange(String source, int i) {
  final char = source[i];
  if ('([{<'.contains(char)) return 1;
  if (')]}'.contains(char) || (char == '>' && source[i - 1] != '=')) return -1;
  return 0;
}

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

  /// Gives the named arguments of the `@UnionContract` in its [source], except the discriminator.
  static String _unionOptions(String source) => [
    for (final MapEntry(:key, :value) in _namedArguments(source).entries)
      if (key != 'discriminator') ', $key: $value',
  ].join();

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

  /// The local name of the reader. It is `$f` or `$r` if a field has the name `f` or `r`.
  String _reader(List<FieldElement> fields, String name) =>
      fields.any((field) => field.name == name) ? '\$$name' : name;

  String _object(String contractName, _Shape shape) {
    final f = _reader(shape.fields, 'f');
    final variant = kind == .variant;
    return _fill(_objectText, {
      'contract': variant ? '' : _objectContract(contractName),
      'readDoc': variant ? '/// Reads the variant [$className] of a union.\n' : '',
      'className': className,
      'f': f,
      'reads': _readLines(shape, f),
      'build': _build(f, shape),
      'dataType': variant
          ? '/// Gives the Data of the variant [$className], with no discriminator.\nMap<String, Object?>'
          : 'Object?',
      'data': [for (final field in shape.fields) _entry(field)].join('\n'),
    });
  }

  /// Gives the contract `_$<Name>Contract` of the class, with the name [contractName].
  String _objectContract(String contractName) => _fill(_contractText, {
    'className': className,
    'contractName': contractName,
    'nameLiteral': dartLiteral(contractName),
    'schema': _objectSchema(),
  });

  /// Gives the schema of the class: an `ObjectRule`. An `@IncomingBody(strict: false)` or a row is not strict.
  String _objectSchema() {
    final strict = switch (kind) {
      .incomingBody => _classAnnotation.getField('strict')?.toBoolValue() ?? true,
      .incomingRequest || .outgoing || .row || .union || .variant || .issue => kind != .row,
    };
    return strict ? 'ObjectRule(_\$${className}Read)' : 'ObjectRule(_\$${className}Read, strict: false)';
  }

  /// Gives the lines that read the fields of the [shape] with the reader [f].
  static String _readLines(_Shape shape, String f) =>
      shape.reads.map((read) => '  ${read.replaceAll(r'$reader', f)}').join('\n');

  /// Writes the `IssueInfo` of an issue kind, its `fromParams`, and the mixin `_$<Name>Issue` with `descriptor`
  /// and `params`.
  ///
  /// The class must extend `DomainIssue`. The code must not have the prefix `cadence.`, and the status must be from
  /// 400 to 599.
  String? _issue(_Shape shape) {
    final annotation = _classAnnotation;
    final code = _string(annotation, 'code');
    final status = annotation.getField('status')?.toIntValue() ?? 0;
    if (!_validIssue(code, status)) return null;
    final f = _reader(shape.fields, 'f');
    return _fill(_issueText, {
      'className': className,
      'code': dartLiteral(code),
      'status': '$status',
      'f': f,
      'reads': _readLines(shape, f),
      'build': _build(f, shape),
      'params': _paramsOf(shape.fields),
    });
  }

  /// Gives whether the class of the issue kind extends `DomainIssue`, and the [code] and the [status] are correct.
  ///
  /// The function reports an error for each problem.
  bool _validIssue(String code, int status) {
    final domain = type.allSupertypes.any(
      (supertype) =>
          supertype.element.name == 'DomainIssue' &&
          supertype.element.library.uri.toString().startsWith('package:cadence_contract/'),
    );
    if (!domain) _error('a class with `@IssueCode` must extend `DomainIssue`.');
    final codeValid = code.isNotEmpty && !code.startsWith('cadence.');
    if (!codeValid) _error('the code "$code" is empty or has the prefix `cadence.` of the framework.');
    final statusValid = status >= 400 && status <= 599;
    if (!statusValid) _error('the status $status of an issue kind must be from 400 to 599.');
    return domain && codeValid && statusValid;
  }

  /// Gives the getter `params` of the issue kind with the [fields].
  String _paramsOf(List<FieldElement> fields) {
    if (fields.isEmpty) return '  Map<String, Object?> get params => const {};';
    return _fill(_paramsText, {
      'className': className,
      'entries': [for (final field in fields) '      ${dartLiteral(_key(field))}: ${_param(field)},'].join('\n'),
    });
  }

  /// Gives the param of the [field] of `value`. A `null` value is absent from the params.
  String _param(FieldElement field) {
    final data = _data(field);
    if (field.type.nullabilitySuffix != .question) return data;
    return data.contains(' ') ? '?($data)' : '?$data';
  }

  String _request(String contractName, _Shape shape) {
    final r = _reader(shape.fields, 'r');
    final body = _bodyRule;
    final bodyArgument = body == 'none' ? '' : ', body: BodyRule.$body';
    final toRequest = _toRequest(shape.fields);
    final toRequestArgument = toRequest == null ? '' : ', toRequest: _\$${className}ToRequest';
    return '''
/// The request contract `$contractName` of [$className].
const _\$${className}Contract = RequestContract<$className>(name: ${dartLiteral(contractName)}, read: _\$${className}Read$bodyArgument$toRequestArgument);

Checked<$className> _\$${className}Read(RequestReader $r) {
${shape.reads.map((read) => '  ${read.replaceAll(r'$reader', r)}').join('\n')}
  ${_build(r, shape)}
}
${toRequest ?? ''}''';
  }

  /// Writes the function `toRequest` of the client, or gives `null` if a field has a type with no Data.
  ///
  /// The function puts each field in its part of the request with `RequestText`. A `null` value, and an empty list
  /// in the query, are absent. The cookies go in the header `cookie`.
  String? _toRequest(List<FieldElement> fields) {
    if (fields.any((field) => rules.dataOf(types.promoteToNonNull(field.type), 'value') == null)) return null;
    final parts = (path: <String>[], query: <String>[], headers: <String>[], cookies: <String>[], body: <String>[]);
    for (final field in fields) {
      _addRequestPart(field, parts);
    }
    if (parts.cookies.isNotEmpty) parts.headers.add("'cookie': ?RequestText.cookies({${parts.cookies.join(' ')}}),");
    final written = [
      if (parts.path.isNotEmpty) 'path: {${parts.path.join(' ')}},',
      if (parts.query.isNotEmpty) 'query: {${parts.query.join(' ')}},',
      if (parts.headers.isNotEmpty) 'headers: {${parts.headers.join(' ')}},',
      if (parts.body.lastOrNull case final body?) 'body: $body,',
    ];
    return _fill(_toRequestText, {
      'className': className,
      'const': written.isEmpty ? 'const ' : '',
      'parts': written.join(' '),
    });
  }

  /// Adds the value of the [field] to its part of the request in the [parts]: path, query, headers, cookies or body.
  void _addRequestPart(FieldElement field, _RequestParts parts) {
    final data = _data(field);
    final annotations = _annotationsOf(field);
    String nameOf(String source) => dartLiteral(_string(annotations[source]!.$1, 'name'));
    if (annotations.containsKey('Path')) {
      parts.path.add('${nameOf('Path')}: RequestText.of($data)!,');
    } else if (annotations.containsKey('Query')) {
      parts.query.add('${nameOf('Query')}: ?RequestText.query($data${_isCsv(annotations) ? ', csv: true' : ''}),');
    } else if (annotations.containsKey('Header')) {
      parts.headers.add('${nameOf('Header')}: ?RequestText.of($data),');
    } else if (annotations.containsKey('CookieParam')) {
      parts.cookies.add('${nameOf('CookieParam')}: $data,');
    } else {
      parts.body.add(data);
    }
  }

  /// Gives whether the query parameter of the [annotations] has its items in one text, with a comma between them.
  static bool _isCsv(Map<String, (DartObject, String)> annotations) {
    final rule = annotations['Rule']?.$1.getField('rule');
    return (annotations['Query']!.$1.getField('csv')?.toBoolValue() ?? false) ||
        (rule?.getField('csv')?.toBoolValue() ?? false);
  }

  /// The name of the `BodyRule` of the request, for example `required`.
  String get _bodyRule => _classAnnotation.getField('body')?.getField('_name')?.toStringValue() ?? 'none';

  /// Adds an error if the `BodyRule` of the request and its `@Body()` field do not agree.
  void _checkBody(List<FieldElement> fields) {
    final body = _bodyRule;
    final hasBody = fields.any((field) => _annotationsOf(field).containsKey('Body'));
    if (body == 'none' && hasBody) _error('a `@Body()` field needs `body: BodyRule.optional` or `BodyRule.required`.');
    if (body != 'none' && !hasBody) _error('`body: BodyRule.$body` needs a field with `@Body()`.');
  }

  /// Gives the [shape] with the reads of the [groups] of `@Together` after its own reads.
  static _Shape _grouped(List<String> groups, _Shape shape) =>
      (reads: [...shape.reads, ...groups], arguments: shape.arguments, fields: shape.fields);

  /// Gives the call to `build`, with the rules across fields of the `@Check` annotations.
  String _build(String reader, _Shape shape) {
    final constant = shape.arguments.isEmpty && (type.unnamedConstructor?.isConst ?? false);
    final value = constant ? 'const $className()' : '$className(${shape.arguments.join(', ')})';
    final construct = '$reader.build(() => $value)';
    final checks = [
      for (final annotation in type.metadata.annotations)
        if (_cadenceName(annotation.computeConstantValue()) == 'Check') _argument(annotation.toSource()),
    ];
    if (checks.isEmpty) return 'return $construct;';
    final calls = checks.map((check) => '$check(value)').join(', ');
    return 'return $construct.andThen((value) => Checked.every([$calls]).map((_) => value));';
  }

  /// Gives the text that makes a set of the list that the reader gives, if the field is in [_sets].
  String _toSet(String? name) {
    if (!_sets.contains(name)) return '';
    final field = type.fields.firstWhere((field) => field.name == name);
    return field.type.nullabilitySuffix == .question ? '?.toSet()' : '.toSet()';
  }

  /// Gives the value type of a field of the type `Patch<T>` of `cadence_contract`, or `null` for another type.
  ///
  /// A nullable value type, for example `Patch<String?>`, marks a field that a client can clear with `null`.
  static DartType? _patchValue(DartType type) => switch (type) {
    InterfaceType(:final element, typeArguments: [final value])
        when element.name == 'Patch' && element.library.uri.toString().startsWith('package:cadence_contract/') =>
      value,
    _ => null,
  };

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

  /// Gives the text of the dartdoc comment of [field], or `null` if it has no comment.
  ///
  /// The lines of a paragraph join with a space, and the paragraphs join with an empty line.
  static String? _documentation(FieldElement field) {
    final comment = field.documentationComment;
    if (comment == null) return null;
    final lines = [for (final line in comment.split('\n')) line.trim().replaceFirst(RegExp(r'^///\s?'), '').trim()];
    final paragraphs = lines.join('\n').split(RegExp(r'\n\s*\n'));
    final text = paragraphs.map((paragraph) => paragraph.split('\n').join(' ').trim()).join('\n\n').trim();
    return text.isEmpty ? null : text;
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

  /// Gives each annotation of the [annotations] that tells the part of the request, with its name.
  static List<(String, (DartObject, String))> _sourcesOf(Map<String, (DartObject, String)> annotations) => [
    for (final source in const ['Path', 'Query', 'Header', 'CookieParam', 'Body'])
      if (annotations[source] case final annotation?) (source, annotation),
  ];

  /// Gives the method of the request reader for a field of the [source], or `null` if no method fits.
  static String? _requestMethod(String source, {required bool hasDefault, required bool nullable}) =>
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

  /// Gives the type of the value that the [rule] gives: the type argument of its `Schema`, or `null`.
  static DartType? _outputOf(DartObject rule) {
    final ruleType = rule.getField('rule')?.type;
    if (ruleType is! InterfaceType) return null;
    final schema = [ruleType, ...ruleType.allSupertypes].where((type) => type.element.name == 'Schema').firstOrNull;
    return schema?.typeArguments.single;
  }

  /// Gives `true` if the [output] is a `List<E>` and the [valueType] is a `Set<E>`.
  bool _listForSet(DartType output, DartType valueType) =>
      output is InterfaceType &&
      output.isDartCoreList &&
      valueType is InterfaceType &&
      valueType.isDartCoreSet &&
      types.isAssignableTo(output.typeArguments.single, valueType.typeArguments.single);
}
