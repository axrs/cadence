part of 'client_responses.dart';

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
