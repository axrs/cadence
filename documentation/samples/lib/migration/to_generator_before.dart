/// The hand-written contracts before the move to the generator.
///
/// Each field has the description of its dartdoc in a `Described` rule. Thus the snapshot does not change after the
/// move.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'rename_rules.dart';

// #docregion body
/// The body of a request that renames a note.
final class IncomingRenameBody {
  /// Makes the body.
  const IncomingRenameBody({required this.title});

  /// The new title of the note.
  final String title;

  /// The contract of the body.
  static const contract = Contract<IncomingRenameBody>(
    name: 'IncomingRenameBody',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<IncomingRenameBody> _read(ObjectReader f) {
    final title = f.required('title', const Described(RenameRules.title, 'The new title of the note.'));
    return f.build(() => IncomingRenameBody(title: title.value));
  }

  static Object? _toData(IncomingRenameBody body) => {'title': body.title};
}
// #enddocregion body

// #docregion request
/// A request that renames a note.
final class IncomingRenameNote {
  /// Makes the request.
  const IncomingRenameNote({required this.noteId, required this.notify, required this.body});

  /// The id of the note, from the path.
  final String noteId;

  /// Whether to tell the other users of the note.
  final bool notify;

  /// The new title.
  final IncomingRenameBody body;

  /// The contract of the request.
  static const contract = RequestContract<IncomingRenameNote>(
    name: 'IncomingRenameNote',
    read: _read,
    body: .required,
  );

  static Checked<IncomingRenameNote> _read(RequestReader r) {
    final noteId = r.path('noteId', const Described(RenameRules.noteId, 'The id of the note, from the path.'));
    final notify = r.queryOr('notify', const Described(Flag(), 'Whether to tell the other users of the note.'), false);
    final body = r.body(Described(IncomingRenameBody.contract.schema, 'The new title.'));
    return r.build(() => IncomingRenameNote(noteId: noteId.value, notify: notify.value, body: body.value));
  }
}
// #enddocregion request
