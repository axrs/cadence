/// The samples of the guide to logs, the request logger and redaction.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';

import '../concepts/architecture.dart';

// #docregion handler
/// Gives a note, and writes one line to the log of the request.
final class LoggedNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const LoggedNoteHandler(this.notes);

  /// The store.
  final NoteStore notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final note = notes.notes[incoming];
    if (note == null) return Reply.fail(NotFound('note', incoming));
    // A short event name as the message, and each value in a field.
    ctx.logger.info('note.read', {'noteId': incoming, 'length': note.text.length});
    return Reply.ok(Note.contract.of(note));
  }
}
// #enddocregion handler

/// The routes of the sample.
const loggedRoutes = <Route<Object?, NotesDeps>>[Route<String, NotesDeps>.of(getNote, _handler)];

LoggedNoteHandler _handler(NotesDeps deps) => LoggedNoteHandler(deps.notes);

// #docregion outputs
/// JSON lines for a collector at `info`, and text lines for a person at `warn`. A text longer than 120 characters
/// is cut.
Observability observabilityOf({required LineWriter collector, required LineWriter person}) => Observability(
  logs: LogPolicy(
    outputs: [
      LogOutput(write: collector),
      LogOutput(write: person, format: LogFormat.text, minLevel: LogLevel.warn),
    ],
  ),
  redaction: const Redaction.standard(maxValueLength: 120),
);
// #enddocregion outputs

// #docregion server
/// The logs of a server: JSON lines on the standard output, and the warnings in a file that the operator chooses.
///
/// If the file does not open, the result is a `Fail`. Then the server does not start.
Checked<Observability> serverObservability(Map<String, String> environment) =>
    LogOutputs.file(environment['NOTES_WARN_LOG'] ?? 'logs/warnings.log', minLevel: LogLevel.warn).map(
      (warnings) => Observability(logs: LogPolicy(outputs: [LogOutputs.stdout(), warnings])),
    );
// #enddocregion server
