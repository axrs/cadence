/// The samples of the page about contracts, rules and schemas.
library;

import 'package:cadence_contract/cadence_contract.dart';

// #docregion incoming
/// The color of a note.
enum NoteColor {
  /// The default color.
  plain,

  /// A yellow note.
  yellow,

  /// A red note, for something urgent.
  red,
}

/// A new note, as a client sends it in the body of `POST /notes`.
final class IncomingNoteBody {
  /// Makes the body.
  const IncomingNoteBody({required this.text, required this.tags, required this.color, this.remindAt});

  /// The text, with no spaces at the start and the end.
  final String text;

  /// The tags, each one time.
  final List<String> tags;

  /// The color. If the client does not send it, the color is `plain`.
  final NoteColor color;

  /// When to remind the user, or `null` for no reminder.
  final DateTime? remindAt;

  /// The rule of the body. It is `const`, so the app reads it with no work at the start.
  static const schema = ObjectRule<IncomingNoteBody>(_read);

  static Checked<IncomingNoteBody> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(trim: true, minLength: 1, maxLength: 280));
    final tags = f.withDefault('tags', const Many(TextRule(maxLength: 20), maxItems: 5, unique: true), <String>[]);
    final color = f.withDefault('color', const Choice(NoteColor.values), NoteColor.plain);
    final remindAt = f.optional('remindAt', const Timestamp());
    return f.build(
      () => IncomingNoteBody(text: text.value, tags: tags.value, color: color.value, remindAt: remindAt.value),
    );
  }
}
// #enddocregion incoming

// #docregion request
/// The request `PUT /notes/:noteId?notify=true`: the id from the path, a flag from the query, and the body.
final class IncomingPutNote {
  /// Makes the request.
  const IncomingPutNote({required this.noteId, required this.notify, required this.body});

  /// The id of the note, from the path.
  final String noteId;

  /// Whether to tell the other users of the note, from the query.
  final bool notify;

  /// The new note, from the body.
  final IncomingNoteBody body;

  /// The contract of the request. It reads the path, the query and the body, and gives all their issues together.
  static const contract = RequestContract<IncomingPutNote>(
    name: 'IncomingPutNote',
    read: _read,
    body: .required,
  );

  static Checked<IncomingPutNote> _read(RequestReader r) {
    final noteId = r.path('noteId', const TextRule(maxLength: 64, pattern: r'^nte_[0-9]+$', patternName: 'note_id'));
    final notify = r.queryOr('notify', const Flag(), false);
    final body = r.body(IncomingNoteBody.schema);
    return r.build(() => IncomingPutNote(noteId: noteId.value, notify: notify.value, body: body.value));
  }
}
// #enddocregion request

// #docregion union
/// Where a note goes after its reminder: one of two shapes, chosen by the field `type`.
sealed class IncomingAfterReminder {
  /// Makes the value.
  const IncomingAfterReminder();

  /// The rule of the value. The field `type` chooses the variant.
  static const schema = Union<IncomingAfterReminder>('type', {
    'archive': ObjectRule(_archive),
    'snooze': ObjectRule(_snooze),
  });

  static Checked<IncomingAfterReminder> _archive(ObjectReader f) => f.build(() => const ArchiveAfter());

  static Checked<IncomingAfterReminder> _snooze(ObjectReader f) {
    final minutes = f.required('minutes', const Integer(min: 5, max: 1440));
    return f.build(() => SnoozeAfter(minutes.value));
  }
}

/// Archive the note after its reminder: `{"type": "archive"}`.
final class ArchiveAfter extends IncomingAfterReminder {
  /// Makes the value.
  const ArchiveAfter();
}

/// Remind the user again after [minutes]: `{"type": "snooze", "minutes": 30}`.
final class SnoozeAfter extends IncomingAfterReminder {
  /// Makes the value.
  const SnoozeAfter(this.minutes);

  /// The minutes before the next reminder.
  final int minutes;
}
// #enddocregion union

// #docregion outgoing
/// A note, as the server sends it.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.text, required this.tags});

  /// The id of the note.
  final String id;

  /// The text of the note.
  final String text;

  /// The tags of the note.
  final List<String> tags;

  /// The contract of the note. The engine checks each response against the rule before it sends it.
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The id of the note, for example `nte_1`.'));
    final text = f.required('text', const TextRule(minLength: 1));
    final tags = f.required('tags', const Many(TextRule()));
    return f.build(() => OutgoingNote(id: id.value, text: text.value, tags: tags.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'text': note.text, 'tags': note.tags};
}
// #enddocregion outgoing

// #docregion patch
/// A change to a note, as a JSON merge patch: a missing key keeps the value, `null` clears it, and a value sets it.
final class IncomingNotePatch {
  /// Makes the change.
  const IncomingNotePatch({
    required this.text,
    required this.remindAt,
    required this.latitude,
    required this.longitude,
  });

  /// The new text. A note must have a text, so `null` is `NullNotAllowed`.
  final Patch<String> text;

  /// The new time of the reminder. `null` clears the reminder.
  final Patch<DateTime> remindAt;

  /// The place of the note: the latitude and the longitude come together.
  final Patch<double> latitude;

  /// The longitude of the place.
  final Patch<double> longitude;

  /// The rule of the body.
  static const schema = ObjectRule<IncomingNotePatch>(_read);

  static Checked<IncomingNotePatch> _read(ObjectReader f) {
    final text = f.patch('text', const TextRule(trim: true, minLength: 1, maxLength: 280));
    final remindAt = f.patch('remindAt', const Timestamp(), clearable: true);
    final latitude = f.patch('latitude', const Number(min: -90, max: 90), clearable: true);
    final longitude = f.patch('longitude', const Number(min: -180, max: 180), clearable: true);
    f.together(const ['latitude', 'longitude']);
    return f.build(
      () => IncomingNotePatch(
        text: text.value,
        remindAt: remindAt.value,
        latitude: latitude.value,
        longitude: longitude.value,
      ),
    );
  }

  static Checked<(String, IncomingNotePatch)> _readEndpoint(RequestReader r) {
    final id = r.path('noteId', const TextRule(minLength: 1));
    final patch = r.body(schema);
    return r.build(() => (id.value, patch.value));
  }

  /// `PATCH /notes/:noteId`. The endpoint accepts `application/merge-patch+json` and `application/json`.
  static const endpoint = Endpoint.patch(
    '/notes/:noteId',
    name: 'PatchNote',
    incoming: RequestContract(name: 'IncomingPatchNote', read: _readEndpoint, body: .required),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'The same patch gives the same note each time.'),
    responses: {204: ResponseSpec.empty()},
  );
}
// #enddocregion patch
