part of 'contract_generator.dart';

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
