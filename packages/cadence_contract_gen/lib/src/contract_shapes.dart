part of 'contract_generator.dart';

/// The steps of [_ClassWriter] that write the contract of an object, an issue or a request.
extension _ContractShapes on _ClassWriter {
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
    final many = field.type.isDartCoreList || field.type.isDartCoreSet;
    if (annotations.containsKey('Path')) {
      // A list is one text with commas. If the list has no text that the server can read back, the parameter is
      // absent, and the client refuses the request.
      parts.path.add(
        many ? '${nameOf('Path')}: ?RequestText.csv($data),' : '${nameOf('Path')}: RequestText.of($data)!,',
      );
    } else if (annotations.containsKey('Query')) {
      parts.query.add('${nameOf('Query')}: ?RequestText.query($data${_isCsv(annotations) ? ', csv: true' : ''}),');
    } else if (annotations.containsKey('Header')) {
      parts.headers.add('${nameOf('Header')}: ?RequestText.${many ? 'csv' : 'of'}($data),');
    } else if (annotations.containsKey('CookieParam')) {
      parts.cookies.add('${nameOf('CookieParam')}: $data,');
    } else {
      parts.body.add(data);
    }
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
}

/// Gives the lines that read the fields of the [shape] with the reader [f].
String _readLines(_Shape shape, String f) =>
    shape.reads.map((read) => '  ${read.replaceAll(r'$reader', f)}').join('\n');

/// Gives whether the query parameter of the [annotations] has its items in one text, with a comma between them.
bool _isCsv(Map<String, (DartObject, String)> annotations) {
  final rule = annotations['Rule']?.$1.getField('rule');
  return (annotations['Query']!.$1.getField('csv')?.toBoolValue() ?? false) ||
      (rule?.getField('csv')?.toBoolValue() ?? false);
}

/// Gives the [shape] with the reads of the [groups] of `@Together` after its own reads.
_Shape _grouped(List<String> groups, _Shape shape) =>
    (reads: [...shape.reads, ...groups], arguments: shape.arguments, fields: shape.fields);
