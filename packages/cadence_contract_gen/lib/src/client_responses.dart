/// Writes the typed client results of the endpoints of a library.
library;

import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import 'dart_literal.dart';
import 'generated_file.dart';

/// The result of the generator of client results for one library.
final class GeneratedResponses {
  const GeneratedResponses._(this.source, this.errors);

  /// The formatted source of the library, or `null` if there is no source.
  ///
  /// The source is `null` if the library has no `const` endpoint, or if [errors] is not empty.
  final String? source;

  /// Each problem in the endpoints. The generator writes no source if there is a problem.
  final List<String> errors;
}

/// Writes the library with a sealed result type for each `const` endpoint at the top level of [library].
///
/// The written library imports the file [source], for example `endpoints.dart`, and `cadence_treble`. For each
/// endpoint, it has:
///
/// * a sealed class `<Name>Response`;
/// * one class for each status of less than 400 that is not a stream;
/// * the class `<Name>Problem` for each status of 400 or more;
/// * the typed call `<endpoint>Typed`.
///
/// This function collects each problem in each endpoint, and does not throw.
GeneratedResponses generateClientResponses(LibraryElement library, {required String source}) {
  final errors = <String>[];
  final imports = {source};
  // The writers add the imports that the types need. Thus write the endpoints before the imports.
  final parts = [
    for (final variable in library.topLevelVariables)
      if (variable.isConst && _endpointType(variable.type) != null)
        ?_endpointOf(library, variable, imports: imports, errors: errors),
  ];
  if (errors.isNotEmpty || parts.isEmpty) return GeneratedResponses._(null, errors);
  final text = [generatedHeader, '', ..._importLines(imports), '', ...parts].join('\n');
  final formatted = formatGenerated(text, library);
  return GeneratedResponses._(formatted.text, [...errors, ?formatted.error]);
}

/// Gives the source of the endpoint [variable] of the [library], or `null` if it has a problem.
///
/// Adds the imports that the source needs to [imports], and each problem to [errors].
String? _endpointOf(
  LibraryElement library,
  TopLevelVariableElement variable, {
  required Set<String> imports,
  required List<String> errors,
}) {
  final value = variable.computeConstantValue();
  final name = variable.name;
  if (value == null || name == null) {
    errors.add('${variable.displayName}: the value of the endpoint is not a constant.');
    return null;
  }
  return _EndpointWriter(library, imports, errors, variable: name, value: value).write();
}

/// Gives the import lines of the [imports]: `cadence_treble`, the packages, an empty line, and the relative files.
List<String> _importLines(Set<String> imports) {
  const treble = 'package:cadence_treble/cadence_treble.dart';
  final packages = [
    for (final uri in imports)
      if (uri.startsWith('package:')) uri,
  ]..sort();
  final relative = [
    for (final uri in imports)
      if (!uri.startsWith('package:')) uri,
  ]..sort();
  return [
    "import '$treble';",
    for (final uri in packages)
      if (uri != treble) "import '$uri';",
    '',
    for (final uri in relative) "import '$uri';",
  ];
}

/// Gives the `Endpoint` type of `cadence_contract` that [type] is, or `null`.
InterfaceType? _endpointType(DartType type) {
  if (type is! InterfaceType) return null;
  return _cadenceType(type, 'Endpoint');
}

/// Gives the supertype of [type] with the name [name] from `cadence_contract`, or `null`.
InterfaceType? _cadenceType(InterfaceType type, String name) {
  for (final candidate in [type, ...type.allSupertypes]) {
    final element = candidate.element;
    final uri = element.library.uri.toString();
    if (element.name == name && uri.startsWith('package:cadence_contract/')) return candidate;
  }
  return null;
}

/// Gives the name of a Dart field for the header [header], for example `xTotalCount` for `x-total-count`.
String _fieldOf(String header) {
  final words = header.toLowerCase().split(RegExp('[^a-z0-9]+')).where((word) => word.isNotEmpty).toList();
  if (words.isEmpty) return '';
  return [words.first, for (final word in words.skip(1)) word[0].toUpperCase() + word.substring(1)].join();
}

final _identifier = RegExp(r'^[A-Za-z_$][\w$]*$');

/// Gives the [text] with the value of each placeholder `{{name}}` of the [values], in one pass.
String _filled(String text, Map<String, String> values) =>
    text.replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (match) => values[match[1]] ?? match[0]!);

/// The text of the result types and the typed call of an endpoint. [_EndpointWriter.write] fills it.
const _endpointText = '''
/// The typed result of `{{variable}}`: one class for each documented status.
sealed class {{base}} {
  const {{base}}({required this.meta});

  /// The metadata of the response.
  final ResponseMeta meta;
}

{{classes}}/// A status of 400 or more of `{{variable}}`, with the issues of the problem.
final class {{problem}} extends {{base}} {
  /// Makes the result from the [problem] response.
  {{problem}}(this.problem) : super(meta: problem.meta);

  /// The problem response.
  final ProblemResponse problem;
}

/// The typed call of `{{variable}}`. Each documented status gives a value of [{{base}}].
final TypedEndpoint<{{incoming}}, {{base}}> {{variable}}Typed = {{variable}}.typed<{{base}}>(
  on: {{{mappers}}},
  problem: {{problem}}.new,
);
''';

/// One documented status of an endpoint. The fields are:
///
/// - `name`: the name of the result class of the status.
/// - `status`: the status code.
/// - `body`: the Dart type of the body, or `null` if the status has no body.
/// - `fields`: the field, the type, the read expression and the header name of each header.
typedef _Variant = ({String name, int status, String? body, List<(String, String, String, String)> fields});

/// Writes the result types and the typed call of one endpoint.
final class _EndpointWriter {
  _EndpointWriter(this.library, this.imports, this.errors, {required this.variable, required this.value});

  final String variable;
  final DartObject value;
  final LibraryElement library;
  final Set<String> imports;
  final List<String> errors;

  String? write() {
    final name = value.getField('name')?.toStringValue() ?? '';
    final incoming = _endpointType(value.type!)?.typeArguments.single;
    if (!_identifier.hasMatch(name) || incoming == null) {
      errors.add('$variable: the name "$name" of the endpoint is not a Dart class name.');
      return null;
    }
    final base = '${name}Response';
    final problem = '${name}Problem';
    final names = {base, problem};
    final variants = [for (final response in _statuses()) ?_variantOf(name, names, response)];
    return _filled(_endpointText, {
      'variable': variable,
      'base': base,
      'problem': problem,
      'classes': [for (final variant in variants) '${_variant(base, variant)}\n'].join(),
      'incoming': _typeName(incoming),
      'mappers': [for (final variant in variants) _mapper(variant)].join(),
    });
  }

  /// Gives each documented status of the endpoint with its response, in the sequence of the status codes.
  List<(int, DartObject)> _statuses() {
    final responses = value.getField('responses')?.toMapValue() ?? const {};
    return [
      for (final MapEntry(:key, :value) in responses.entries)
        if ((key?.toIntValue(), value) case (final int status, final DartObject spec)) (status, spec),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
  }

  /// Gives the result class of the [response] of the endpoint [endpoint], or `null` if the status has no class.
  ///
  /// A status of 400 or more, a problem and a stream have no class. If the name of the class is not correct, or a
  /// different status has the name in [names], adds a problem to [errors].
  _Variant? _variantOf(String endpoint, Set<String> names, (int, DartObject) response) {
    final (status, spec) = response;
    final isProblem = spec.getField('issues')?.toSetValue()?.isNotEmpty ?? false;
    if (status >= 400 || isProblem || (spec.getField('streams')?.toBoolValue() ?? false)) return null;
    final variant = spec.getField('name')?.toStringValue() ?? '$endpoint$status';
    if (!_identifier.hasMatch(variant)) {
      errors.add('$variable: the name "$variant" of the status $status is not a Dart class name.');
      return null;
    }
    if (!names.add(variant)) {
      errors.add('$variable: the name "$variant" of the status $status is used two times.');
      return null;
    }
    final headers = [
      for (final header in spec.getField('headers')?.toSetValue() ?? const <DartObject>{}) ?header.toStringValue(),
    ]..sort();
    final fields = [for (final header in headers) ?_headerField(status, header)];
    return (name: variant, status: status, body: _bodyOf(spec), fields: fields);
  }

  /// Gives the field, the type, the read expression and the name of the [header] of the [status].
  ///
  /// If the header gives no usable name of a field, adds a problem to [errors] and gives `null`.
  (String, String, String, String)? _headerField(int status, String header) {
    final field = _fieldOf(header);
    if (!_identifier.hasMatch(field) || field == 'body' || field == 'meta') {
      errors.add('$variable: the header "$header" of the status $status gives no usable field name.');
      return null;
    }
    final (type, read) = switch (field) {
      'location' => ('Uri', 'meta.location'),
      'etag' => ('String', 'meta.etag'),
      _ => ('String', 'meta.headers.first(${dartLiteral(header)})'),
    };
    return (field, type, read, header);
  }

  /// Gives the Dart type of the body of [spec], or `null` if the status has no body.
  String? _bodyOf(DartObject spec) {
    final contract = spec.getField('contract');
    if (contract != null && !contract.isNull) return _contractType(contract);
    final versions = spec.getField('versions')?.toListValue() ?? const [];
    if (versions.isEmpty) return null;
    final types = {for (final version in versions) _contractType(version.getField(r'$2'))};
    return types.length == 1 ? types.single : 'Object?';
  }

  String _contractType(DartObject? contract) {
    if (contract?.type case final InterfaceType type) {
      if (_cadenceType(type, 'Contract')?.typeArguments.single case final body?) return _typeName(body);
    }
    return 'Object?';
  }

  /// Gives the source of [type], and adds the import of each library that it needs.
  String _typeName(DartType type) {
    if (type is InterfaceType) {
      _addImport(type.element.library);
      type.typeArguments.forEach(_typeName);
    }
    return type.getDisplayString();
  }

  void _addImport(LibraryElement element) {
    final uri = element.uri;
    if (uri.isScheme('dart') || element == library) return;
    if (uri.isScheme('package')) {
      imports.add('$uri');
      return;
    }
    final own = library.uri.pathSegments;
    final other = uri.pathSegments;
    if (own.length == other.length && own.take(own.length - 1).join('/') == other.take(other.length - 1).join('/')) {
      imports.add(other.last);
      return;
    }
    errors.add('$variable: the library $uri is not in a package or in the folder of the endpoint.');
  }

  String _variant(String base, _Variant variant) {
    final (name: _, :status, :body, :fields) = variant;
    final parameters = [
      if (body != null) 'this.body',
      '{${[for (final (field, _, _, _) in fields) 'required this.$field', 'required super.meta'].join(', ')}}',
    ];
    return [
      '/// The status $status of `$variable`.',
      'final class ${variant.name} extends $base {',
      '  /// Makes the result of the status $status.',
      '  const ${variant.name}(${parameters.join(', ')});',
      if (body != null) ...['', '  /// The body of the response.', '  final $body body;'],
      for (final (field, type, _, header) in fields) ...[
        '',
        '  /// The value of the `$header` header.',
        '  final $type $field;',
      ],
      '}',
      '',
    ].join('\n');
  }

  String _mapper(_Variant variant) {
    final (:name, :status, :body, :fields) = variant;
    final arguments = [
      if (body != null) body == 'Object?' ? 'body' : 'body as $body',
      for (final (field, _, _, _) in fields) '$field: $field',
      'meta: meta',
    ].join(', ');
    if (fields.isEmpty) return '$status: (body, meta) => $name($arguments),';
    return [
      '$status: (body, meta) {',
      for (final (field, _, read, _) in fields) 'final $field = $read;',
      'if (${[for (final (field, _, _, _) in fields) '$field == null'].join(' || ')}) return null;',
      'return $name($arguments);',
      '},',
    ].join('\n');
  }
}
