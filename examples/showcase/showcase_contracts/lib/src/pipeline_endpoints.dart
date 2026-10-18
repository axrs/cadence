/// The endpoints of the work around a request: streams, effects with the outbox, and jobs. The upload routes come
/// from `cadence_uploads`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'convention_endpoints.dart';
import 'messages.dart';

Checked<void> _readNothing(RequestReader r) => r.build(() {});

Checked<IncomingNote> _readNote(RequestReader r) {
  final note = r.body(IncomingNote.rule);
  return r.build(() => note());
}

const _nothing = RequestContract<void>(name: 'IncomingNothing', read: _readNothing);
const _note = RequestContract<IncomingNote>(name: 'IncomingPipelineNote', read: _readNote, body: BodyRule.required);
const _message = {200: ResponseSpec.of(OutgoingMessage.contract)};
const _recorded = Idempotency.notApplicable(reason: 'the showcase keeps each event and each job');

/// The event of a saved note. The outbox keeps it in the transaction of the request.
final class NoteSaved {
  /// Makes the event.
  const NoteSaved(this.title);

  /// The title of the note.
  final String title;

  /// The contract of the event.
  static const contract = Contract<NoteSaved>(name: 'NoteSaved', schema: ObjectRule(_read), toData: _toData);

  static Checked<NoteSaved> _read(ObjectReader f) {
    final title = f.required('title', const TextRule());
    return f.build(() => NoteSaved(title()));
  }

  static Object? _toData(NoteSaved event) => {'title': event.title};
}

/// `GET /pipeline/stream`: the colours as a stream, one item at a time. NDJSON is the default.
const getStream = Endpoint<void>.get(
  '/pipeline/stream',
  name: 'GetStream',
  incoming: _nothing,
  authentication: Authentication.none,
  responses: {200: ResponseSpec.stream(colourContract)},
);

/// `POST /pipeline/events`: records the effect `NoteSaved`, and gives `202`. The engine delivers it after the
/// response.
const postEvent = Endpoint<IncomingNote>.post(
  '/pipeline/events',
  name: 'PostEvent',
  incoming: _note,
  authentication: Authentication.none,
  idempotency: _recorded,
  responses: {202: ResponseSpec.empty()},
);

/// `GET /pipeline/events`: the titles of the delivered events.
const getEvents = Endpoint<void>.get(
  '/pipeline/events',
  name: 'GetEvents',
  incoming: _nothing,
  authentication: Authentication.none,
  responses: _message,
);

/// `POST /pipeline/jobs`: enqueues the job `CountLetters`, and gives `202`.
const postJob = Endpoint<IncomingNote>.post(
  '/pipeline/jobs',
  name: 'PostJob',
  incoming: _note,
  authentication: Authentication.none,
  idempotency: _recorded,
  responses: {202: ResponseSpec.empty()},
);

/// `GET /pipeline/jobs`: the number of jobs in the queue.
const getJobs = Endpoint<void>.get(
  '/pipeline/jobs',
  name: 'GetJobs',
  incoming: _nothing,
  authentication: Authentication.none,
  responses: _message,
);
