/// The status of a long-running operation, as a client sees it.
library;

import 'checked.dart';
import 'contract.dart';
import 'issue_kind.dart';
import 'rules/choice.dart';
import 'rules/many.dart';
import 'rules/number_rules.dart';
import 'rules/object_rule.dart';
import 'rules/text_rule.dart';
import 'rules/value_rules.dart';
import 'rules/wrapped_rules.dart';

/// The status of a long-running operation: the body of `202 Accepted` and of the status resource.
///
/// A handler starts the operation with `ctx.effects.startOperation`, and a job runs it. The job writes its progress
/// and the location of its result. The client reads the status again until the state is finished. Then it gets the
/// result at [location], with the contract of that resource.
///
/// The status has no result Data, so each state has one contract that a client and an OpenAPI document can see.
final class OperationStatus {
  /// Makes the status.
  const OperationStatus({
    required this.id,
    required this.name,
    required this.state,
    required this.createdAt,
    required this.updatedAt,
    this.progress,
    this.message,
    this.location,
    this.problem,
  });

  /// Makes the status of a new operation [id] of the job [name], at the time [at].
  const OperationStatus.pending(this.id, this.name, DateTime at)
    : state = .pending,
      createdAt = at,
      updatedAt = at,
      progress = null,
      message = null,
      location = null,
      problem = null;

  /// The id of the operation. It is also the id of its job.
  final String id;

  /// The name of the job that runs the operation.
  final String name;

  /// The state of the operation.
  final OperationState state;

  /// Whether the operation is at an end: it succeeded, failed or was cancelled.
  bool get isFinished => state.finished;

  /// The time when the handler started the operation.
  final DateTime createdAt;

  /// The time of the last change.
  final DateTime updatedAt;

  /// The part of the work that is complete, from 0 to 1, or `null` if the job does not tell it.
  final double? progress;

  /// A message for people about the progress, or `null`.
  final String? message;

  /// The URI of the result of a succeeded operation, for example a file, or `null`.
  final Uri? location;

  /// The problem of a failed operation, or `null`. It has the `type`, the `title` and the `status`. For each issue,
  /// it has the `code`, the `source`, the `pointer` and the `message`. [problemOf] makes it from the Data of `Problem.toData`.
  final Map<String, Object?>? problem;

  /// The contract of the status.
  static const contract = Contract<OperationStatus>(
    name: 'OperationStatus',
    schema: ObjectRule(_read),
    toData: toData,
  );

  static Checked<OperationStatus> _read(ObjectReader f) {
    final required = _readRequired(f);
    final progress = f.optional('progress', const Number(min: 0, max: 1));
    final message = f.optional('message', const TextRule());
    final location = f.optional('location', _location);
    final problem = f.optional('problem', const ObjectRule(_readProblem));
    return f.build(
      () => OperationStatus(
        id: required.id.value,
        name: required.name.value,
        state: required.state.value,
        createdAt: required.createdAt.value,
        updatedAt: required.updatedAt.value,
        progress: progress.value,
        message: message.value,
        location: _uriOf(location.value),
        problem: problem.value,
      ),
    );
  }

  /// Reads the required fields of a status.
  static ({
    Field<String> id,
    Field<String> name,
    Field<OperationState> state,
    Field<DateTime> createdAt,
    Field<DateTime> updatedAt,
  })
  _readRequired(ObjectReader f) => (
    id: f.required('id', const TextRule(minLength: 1)),
    name: f.required('name', const TextRule(minLength: 1)),
    state: f.required('state', const Choice(OperationState.values)),
    createdAt: f.required('createdAt', const Timestamp()),
    updatedAt: f.required('updatedAt', const Timestamp()),
  );

  /// Gives the URI of the [text], or `null`. The rule `_location` accepts only a text that `Uri.tryParse` reads.
  static Uri? _uriOf(String? text) => text == null ? null : Uri.tryParse(text);

  /// Gives the Data of the [status].
  static Map<String, Object?> toData(OperationStatus status) => {
    'id': status.id,
    'name': status.name,
    'state': status.state.name,
    'createdAt': status.createdAt.toUtc().toIso8601String(),
    'updatedAt': status.updatedAt.toUtc().toIso8601String(),
    'progress': ?status.progress,
    'message': ?status.message,
    'location': ?status.location?.toString(),
    'problem': ?switch (status.problem) {
      final problem? => problemOf(problem),
      null => null,
    },
  };

  /// Gives a copy of this status in the state [next] at the time [at], with the other values given.
  ///
  /// The [fraction] is the new [progress], [note] is the new [message], [resultAt] is the new [location], and
  /// [failure] is the new [problem]. A value that you do not give stays as it is. A finished state clears the
  /// [progress] and the [message] if you do not give them.
  OperationStatus to(
    OperationState next,
    DateTime at, {
    double? fraction,
    String? note,
    Uri? resultAt,
    Map<String, Object?>? failure,
  }) => .new(
    id: id,
    name: name,
    state: next,
    createdAt: createdAt,
    updatedAt: at,
    progress: fraction ?? (next.finished ? null : progress),
    message: note ?? (next.finished ? null : message),
    location: resultAt ?? location,
    problem: failure ?? problem,
  );

  /// The rule of `location`: a URI reference that `Uri.tryParse` reads.
  static const _location = Refined(TextRule(minLength: 1, description: 'A URI reference.'), _isUri, _notUri);

  static bool _isUri(String text) => Uri.tryParse(text) != null;

  static IssueKind _notUri(String text) => const InvalidFormat(.uri);

  static Checked<Map<String, Object?>> _readProblem(ObjectReader f) {
    final type = f.required('type', const TextRule());
    final title = f.required('title', const TextRule());
    final status = f.required('status', const Integer(min: 400, max: 599));
    final issues = f.required('issues', const Many(ObjectRule(_readIssue)));
    return f.build(() => {'type': type.value, 'title': title.value, 'status': status.value, 'issues': issues.value});
  }

  static Checked<Map<String, Object?>> _readIssue(ObjectReader f) {
    final code = f.required('code', const TextRule(minLength: 1));
    final source = f.required('source', const TextRule());
    final pointer = f.optional('pointer', const TextRule());
    final message = f.optional('message', const TextRule());
    return f.build(
      () => {'code': code.value, 'source': source.value, 'pointer': ?pointer.value, 'message': ?message.value},
    );
  }

  /// Gives the [problem] with only the keys of the status: the keys of [problem] and of each issue that the
  /// contract reads.
  static Map<String, Object?> problemOf(Map<String, Object?> problem) => {
    'type': problem['type'] ?? 'about:blank',
    'title': problem['title'] ?? '',
    'status': problem['status'] ?? 500,
    'issues': [
      for (final issue in problem['issues'] as List<Object?>? ?? const [])
        if (issue is Map<String, Object?>)
          {
            'code': issue['code'],
            'source': issue['source'],
            'pointer': ?issue['pointer'],
            'message': ?issue['message'],
          },
    ],
  };

  @override
  String toString() => 'OperationStatus($id, $name, ${state.name})';
}

/// The state of a long-running operation.
enum OperationState {
  /// The operation waits for a worker.
  pending,

  /// A worker runs the operation.
  running,

  /// The operation is complete. The status can have a result or its location.
  succeeded,

  /// The operation stopped with a problem.
  failed,

  /// The operation stopped before its end, because a person or the job cancelled it.
  cancelled;

  /// Whether the state does not change again.
  bool get finished => this == succeeded || this == failed || this == cancelled;
}
