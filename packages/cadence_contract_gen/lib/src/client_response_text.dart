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
{{issues}}}

{{issueClasses}}/// The typed call of `{{variable}}`. Each documented status gives a value of [{{base}}].
final TypedEndpoint<{{incoming}}, {{base}}> {{variable}}Typed = {{variable}}.typed<{{base}}>(
  on: {{{mappers}}},
  problem: {{problem}}.new,
);
''';

/// The text of the typed issues in the problem class of an endpoint that declares issues.
const _problemIssuesText = '''

  /// Each issue of the problem, as a class for its kind.
  List<{{issue}}> get issues => [for (final issue in problem.issues) {{issue}}.of(issue)];
''';

/// The text of the sealed issue class of an endpoint. [_EndpointWriter._issueClasses] fills it.
const _issueText = '''
/// An issue of a problem of `{{variable}}`: one class for each kind that the endpoint declares.
sealed class {{issue}} {
  const {{issue}}(this.issue);

  /// Gives the class for the kind of the [issue].
  factory {{issue}}.of(Issue issue) => switch (issue.kind) {
    {{cases}}
    _ => {{other}}(issue),
  };

  /// The issue, with its pointer and its severity.
  final Issue issue;
}

{{kinds}}/// An issue with a different kind, for example an incorrect field or a code that the client does not know.
final class {{other}} extends {{issue}} {
  /// Makes the class for the [issue].
  const {{other}}(super.issue);
}

''';

/// The text of the class of one issue kind.
const _issueKindText = '''
/// The issue `{{code}}`.
final class {{name}} extends {{issue}} {
  /// Makes the class for the [kind] of the [issue].
  const {{name}}(this.kind, super.issue);

  /// The kind, with its typed values.
  final {{kind}} kind;
}

''';
