/// The facts that the metrics and the spans read from a finished trace.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'decision_trace.dart';

/// Reads the facts of a request from its finished trace.
extension TraceFacts on DecisionTrace {
  /// The values of the notes with the [key], in sequence.
  Iterable<Object?> notesOf(String key) => steps
      .whereType<NoteRecorded>()
      .where((note) => note.key == key)
      .map(
        (note) => note.value,
      );

  // #docregion pattern
  /// The API version of the request, from the note `version`. If there is no note, the app has one version: `1`.
  String get apiVersion => switch (notesOf('version').lastOrNull) {
    {'version': final String version} => version,
    _ => '1',
  };
  // #enddocregion pattern

  /// The source of the API version, for example `header`, or `null`.
  String? get versionSource => switch (notesOf('version').lastOrNull) {
    {'source': final String source} => source,
    _ => null,
  };

  /// The issues of the last visit to the node that decided the status.
  Iterable<Issue> get terminalIssues {
    for (final step in steps.reversed) {
      if (step case NodeVisited(:final node, :final issues) when node == terminalNode) return issues ?? const [];
    }
    return const [];
  }

  /// The result of the last unit of work: `commit`, `rollback`, or `none` if no work committed or rolled back.
  String get settleOutcome {
    final events = steps.whereType<WorkEvent>().where((event) => event.kind != .begin);
    return events.lastOrNull?.kind.name ?? 'none';
  }
}
