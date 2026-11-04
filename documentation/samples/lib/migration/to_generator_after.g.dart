// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'to_generator_after.dart';

/// The contract `IncomingRenameBody` of [IncomingRenameBody].
const _$IncomingRenameBodyContract = Contract<IncomingRenameBody>(
  name: 'IncomingRenameBody',
  schema: ObjectRule(_$IncomingRenameBodyRead),
  toData: _$IncomingRenameBodyToData,
);

Checked<IncomingRenameBody> _$IncomingRenameBodyRead(ObjectReader f) {
  final title = f.required('title', const Described(RenameRules.title, 'The new title of the note.'));
  return f.build(() => IncomingRenameBody(title: title.value));
}

Object? _$IncomingRenameBodyToData(IncomingRenameBody value) => {
  'title': value.title,
};

/// The members of [IncomingRenameBody]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingRenameBodyMembers {
  /// The value as a [IncomingRenameBody]. Only [IncomingRenameBody] mixes in this mixin.
  IncomingRenameBody get _$value => this as IncomingRenameBody;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is IncomingRenameBody && other.title == _$value.title;

  @override
  int get hashCode => Object.hashAll([_$value.title]);

  @override
  String toString() => 'IncomingRenameBody(title: ${_$value.title})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingRenameBody copyWith({
    String? title,
  }) => IncomingRenameBody(
    title: title ?? _$value.title,
  );
}

/// The request contract `IncomingRenameNote` of [IncomingRenameNote].
const _$IncomingRenameNoteContract = RequestContract<IncomingRenameNote>(
  name: 'IncomingRenameNote',
  read: _$IncomingRenameNoteRead,
  body: BodyRule.required,
  toRequest: _$IncomingRenameNoteToRequest,
);

Checked<IncomingRenameNote> _$IncomingRenameNoteRead(RequestReader r) {
  final noteId = r.path('noteId', const Described(RenameRules.noteId, 'The id of the note, from the path.'));
  final notify = r.queryOr('notify', const Described(Flag(), 'Whether to tell the other users of the note.'), false);
  final body = r.body(Described(IncomingRenameBody.contract.schema, 'The new title.'));
  return r.build(() => IncomingRenameNote(noteId: noteId.value, notify: notify.value, body: body.value));
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingRenameNoteToRequest(IncomingRenameNote value) => ClientRequestParts(
  path: {
    'noteId': RequestText.of(value.noteId)!,
  },
  query: {
    'notify': ?RequestText.query(value.notify),
  },
  body: IncomingRenameBody.contract.toData(value.body),
);

/// The members of [IncomingRenameNote]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingRenameNoteMembers {
  /// The value as a [IncomingRenameNote]. Only [IncomingRenameNote] mixes in this mixin.
  IncomingRenameNote get _$value => this as IncomingRenameNote;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingRenameNote &&
          other.noteId == _$value.noteId &&
          other.notify == _$value.notify &&
          other.body == _$value.body;

  @override
  int get hashCode => Object.hashAll([_$value.noteId, _$value.notify, _$value.body]);

  @override
  String toString() =>
      'IncomingRenameNote(noteId: ${_$value.noteId}, notify: ${_$value.notify}, body: ${_$value.body})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingRenameNote copyWith({
    String? noteId,
    bool? notify,
    IncomingRenameBody? body,
  }) => IncomingRenameNote(
    noteId: noteId ?? _$value.noteId,
    notify: notify ?? _$value.notify,
    body: body ?? _$value.body,
  );
}
