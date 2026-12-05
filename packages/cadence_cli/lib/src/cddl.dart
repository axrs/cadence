/// The export of schema descriptions as CDDL (RFC 8610).
library;

import 'dart:convert';

import 'package:cadence/cadence.dart' show descriptionOf;
import 'package:cadence_contract/cadence_contract.dart';

/// Changes the descriptions of schemas into CDDL rules, as `CborCodec` writes the Data.
///
/// A timestamp is `tdate` (tag 0), a decimal is `decfrac` (tag 4), and bytes are `bstr`. A big integer is `int`,
/// which includes tags 2 and 3. A description with a name is a rule, and each use of it is the name of the rule. A
/// `Lazy` rule is the name that it has. The first reference has the shape, and the shape is the rule of the name.
///
/// ```dart
/// final writer = CddlWriter()..rule(OutgoingProduct.contract.describe());
/// print(writer.text);
/// ```
final class CddlWriter {
  final Map<String, String> _rules = {};

  /// The rules, by name, in the sequence of their first use.
  Map<String, String> get rules => .unmodifiable(_rules);

  /// The rules as CDDL text, one rule for each line.
  String get text => [for (final MapEntry(:key, :value) in _rules.entries) '$key = $value\n'].join();

  /// Adds the rule of [description] with its name, or with [name] if the description has no name. Gives the name.
  String rule(SchemaDescription description, {String? name}) {
    final ruleName = _ruleName(description.name ?? name ?? 'root');
    if (!_rules.containsKey(ruleName)) {
      // Reserve the name before the children, so a child that uses the name again does not loop.
      _rules[ruleName] = 'any';
      _rules[ruleName] = _type(description);
    }
    return ruleName;
  }

  /// Gives the name of the rule of the `Lazy` rule [name]. If there is no rule of the name, adds the rule of [shape].
  String _reference(String name, SchemaDescription? shape) {
    final ruleName = _ruleName(name);
    if (shape != null && !_rules.containsKey(ruleName)) {
      // Reserve the name before the shape, so a reference inside the shape does not loop.
      _rules[ruleName] = 'any';
      _rules[ruleName] = _type(shape);
    }
    return ruleName;
  }

  /// Gives the CDDL type of [description]. If the description has a name, the type is the name of its rule.
  String type(SchemaDescription description) => description.name == null ? _type(description) : rule(description);

  String _type(SchemaDescription description) {
    final constraints = description.constraints;
    final base = switch (description.type) {
      'string' => _text(constraints),
      'integer' => _range('int', constraints),
      'number' => _range('float', constraints),
      'decimal' => 'decfrac',
      'boolean' => 'bool',
      'bytes' || 'file' => _sized('bstr', constraints),
      'list' => _list(description),
      'map' => _map(description),
      'object' || 'request' => _object(description),
      'union' => _union(description),
      'ref' => _reference('${constraints['name'] ?? ''}', description.children['shape']),
      _ => 'any',
    };
    return _withDefault(constraints, base);
  }

  /// Gives the CDDL type of the map [description]: the number of its keys, the type of a key and the type of a value.
  String _map(SchemaDescription description) {
    final constraints = description.constraints;
    final count = constraints['maxKeys'] == null ? '*' : '0*${constraints['maxKeys'] ?? ''}';
    final key = description.children['key'] == null ? 'tstr' : type(description.children['key']!);
    return '{ $count $key => ${_child(description, 'value')} }';
  }

  /// Gives the type [base] with the default and the `null` of the constraints [constraints].
  String _withDefault(Map<String, Object?> constraints, String base) {
    // The operator `.default` takes a value. A list or a map is not a value of CDDL, so it has no default here.
    // A type of CDDL takes one operator only (RFC 8610). Thus put a range or a control operator in parentheses.
    final operand = base.contains(' ') || base.contains('..') ? '($base)' : base;
    final withDefault = switch (constraints['default']) {
      String _ || num _ || bool _ => '$operand .default ${_literal(constraints['default'])}',
      _ => base,
    };
    return constraints['nullable'] == true ? '$withDefault / null' : withDefault;
  }

  String _child(SchemaDescription description, String key) => switch (description.children[key]) {
    final child? => type(child),
    null => 'any',
  };

  String _text(Map<String, Object?> constraints) {
    if (constraints['enum'] case final List<Object?> values) return '(${values.map(_literal).join(' / ')})';
    if (constraints['format'] == 'timestamp') return 'tdate';
    if (constraints['pattern'] case final String pattern) return 'tstr .regexp ${_literal(_anchorless(pattern))}';
    return _sized('tstr', constraints);
  }

  /// The largest size of CDDL. A range of `.size` needs both ends, so a minimum with no maximum uses it.
  static const _maxSize = '18446744073709551615';

  static String _sized(String base, Map<String, Object?> constraints) =>
      switch ((constraints['minLength'], constraints['maxLength'])) {
        (null, null) => base,
        (final min, final max) => '$base .size (${min ?? 0}..${max ?? _maxSize})',
      };

  static String _range(String base, Map<String, Object?> constraints) =>
      switch ((constraints['minimum'], constraints['maximum'])) {
        (null, null) => base,
        (final min?, final max?) => '$min..$max',
        (final min?, null) => '$base .ge $min',
        (null, final max?) => '$base .le $max',
      };

  String _list(SchemaDescription description) {
    final constraints = description.constraints;
    final occurrence = switch ((constraints['minItems'], constraints['maxItems'])) {
      (null, null) => '*',
      (final min, final max) => '${min ?? ''}*${max ?? ''}',
    };
    return '[$occurrence ${_child(description, 'item')}]';
  }

  String _object(SchemaDescription description, {Map<String, String> first = const {}}) {
    final required = {...description.rules.required};
    final members = [
      for (final MapEntry(:key, :value) in first.entries) '${_key(key)}: $value',
      for (final MapEntry(:key, :value) in description.children.entries)
        '${required.contains(key) || description.type == 'request' ? '' : '? '}${_key(key)}: ${type(value)}',
      if (description.rules.strict == false) '* tstr => any',
    ];
    return members.isEmpty ? '{}' : '{ ${members.join(', ')} }';
  }

  String _union(SchemaDescription description) {
    final discriminator = description.rules.discriminator;
    return [
      for (final MapEntry(:key, :value) in description.children.entries)
        discriminator == null ? type(value) : _object(value, first: {discriminator: _literal(key)}),
    ].join(' / ');
  }

  static final _bare = RegExp(r'^[A-Za-z_@$][A-Za-z0-9_@$.-]*$');

  /// The [pattern] without `^` at the start and `$` at the end. A regular expression of XML Schema, which `.regexp`
  /// uses, always matches the full text, and it has no anchors.
  static String _anchorless(String pattern) =>
      pattern.startsWith('^') && pattern.endsWith(r'$') ? pattern.substring(1, pattern.length - 1) : pattern;

  static String _key(String key) => _bare.hasMatch(key) ? key : _literal(key);

  static String _ruleName(String name) => name.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

  static String _literal(Object? value) => switch (value) {
    String() => jsonEncode(value),
    final num number => '$number',
    final bool flag => '$flag',
    null => 'null',
    _ => jsonEncode('$value'),
  };
}

/// Gives the CDDL rules of one version of a service, from its contract snapshot.
///
/// Each body of a request is the rule `<Endpoint>Body`, if it has no name. Each body of a response is a rule. A
/// response body with no name is `<Endpoint>Response`, or `<Endpoint>Response<status>` if the endpoint has two or
/// more of them. The rule `Problem` is the problem of RFC 9457 with its `issues`.
String cddlDocument(Map<String, Object?> snapshot) {
  final writer = CddlWriter();
  final names = [...snapshot.keys.where((name) => !name.startsWith('@'))]..sort();
  for (final name in names) {
    final endpoint = snapshot[name]! as Map<String, Object?>;
    if (descriptionOf(endpoint['incoming']).children['body'] case final body?) writer.rule(body, name: '${name}Body');
    final bodies = {
      for (final MapEntry(key: status, value: response) in (endpoint['responses']! as Map<String, Object?>).entries)
        if ((response! as Map)['body'] case final body?) status: descriptionOf(body),
    };
    // Two bodies with no name must not get the same name. Then each name has the status.
    final unnamed = bodies.values.where((body) => body.name == null).length;
    for (final MapEntry(key: status, value: body) in bodies.entries) {
      writer.rule(body, name: unnamed > 1 ? '${name}Response$status' : '${name}Response');
    }
  }
  return '; The bodies of the service, as CborCodec writes them (RFC 8610).\n'
      '${writer.text}'
      'Problem = { type: tstr, title: tstr, status: int, ? detail: tstr, ? instance: tstr, ? requestId: tstr, '
      'issues: [* Issue] }\n'
      'Issue = { code: tstr, source: tstr, ? pointer: tstr, ? message: tstr, * tstr => any }\n';
}
