// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'generated_contracts.dart';

/// The contract `IncomingCreateNoteBody` of [IncomingCreateNoteBody].
const _$IncomingCreateNoteBodyContract = Contract<IncomingCreateNoteBody>(
  name: 'IncomingCreateNoteBody',
  schema: ObjectRule(_$IncomingCreateNoteBodyRead),
  toData: _$IncomingCreateNoteBodyToData,
);

Checked<IncomingCreateNoteBody> _$IncomingCreateNoteBodyRead(ObjectReader f) {
  final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
  final colour = f.withDefault(
    'colour',
    const Described(
      Choice(NoteColour.values, wire: _$NoteColourWireName),
      'The colour of the note. If the key is not there, the note is yellow.',
    ),
    NoteColour.yellow,
  );
  final pinned = f.optional(
    'pinned',
    const Described(Flag(), 'Whether the note stays at the top. The key can be absent.'),
  );
  return f.build(() => IncomingCreateNoteBody(title: title.value, colour: colour.value, pinned: pinned.value));
}

Object? _$IncomingCreateNoteBodyToData(IncomingCreateNoteBody value) => {
  'title': value.title,
  'colour': _$NoteColourWireName(value.colour),
  'pinned': value.pinned,
};

/// The members of [IncomingCreateNoteBody]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingCreateNoteBodyMembers {
  /// The value as a [IncomingCreateNoteBody]. Only [IncomingCreateNoteBody] mixes in this mixin.
  IncomingCreateNoteBody get _$value => this as IncomingCreateNoteBody;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingCreateNoteBody &&
          other.title == _$value.title &&
          other.colour == _$value.colour &&
          other.pinned == _$value.pinned;

  @override
  int get hashCode => Object.hashAll([_$value.title, _$value.colour, _$value.pinned]);

  @override
  String toString() =>
      'IncomingCreateNoteBody(title: ${_$value.title}, colour: ${_$value.colour}, pinned: ${_$value.pinned})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingCreateNoteBody copyWith({
    String? title,
    NoteColour? colour,
    Object? pinned = _$keep,
  }) => IncomingCreateNoteBody(
    title: title ?? _$value.title,
    colour: colour ?? _$value.colour,
    pinned: identical(pinned, _$keep) ? _$value.pinned : pinned as bool?,
  );
}

/// The request contract `IncomingCreateNote` of [IncomingCreateNote].
const _$IncomingCreateNoteContract = RequestContract<IncomingCreateNote>(
  name: 'IncomingCreateNote',
  read: _$IncomingCreateNoteRead,
  body: BodyRule.required,
  toRequest: _$IncomingCreateNoteToRequest,
);

Checked<IncomingCreateNote> _$IncomingCreateNoteRead(RequestReader r) {
  final boardId = r.path('boardId', const Described(TextRule(minLength: 1), 'The id of the board, from the path.'));
  final dryRun = r.queryOr(
    'dry_run',
    const Described(Flag(), 'If `true`, the service checks the note and does not keep it.'),
    false,
  );
  final body = r.body(Described(IncomingCreateNoteBody.contract.schema, 'The note.'));
  return r.build(() => IncomingCreateNote(boardId: boardId.value, dryRun: dryRun.value, body: body.value));
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingCreateNoteToRequest(IncomingCreateNote value) => ClientRequestParts(
  path: {
    'boardId': RequestText.of(value.boardId)!,
  },
  query: {
    'dry_run': ?RequestText.query(value.dryRun),
  },
  body: IncomingCreateNoteBody.contract.toData(value.body),
);

/// The members of [IncomingCreateNote]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingCreateNoteMembers {
  /// The value as a [IncomingCreateNote]. Only [IncomingCreateNote] mixes in this mixin.
  IncomingCreateNote get _$value => this as IncomingCreateNote;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingCreateNote &&
          other.boardId == _$value.boardId &&
          other.dryRun == _$value.dryRun &&
          other.body == _$value.body;

  @override
  int get hashCode => Object.hashAll([_$value.boardId, _$value.dryRun, _$value.body]);

  @override
  String toString() =>
      'IncomingCreateNote(boardId: ${_$value.boardId}, dryRun: ${_$value.dryRun}, body: ${_$value.body})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingCreateNote copyWith({
    String? boardId,
    bool? dryRun,
    IncomingCreateNoteBody? body,
  }) => IncomingCreateNote(
    boardId: boardId ?? _$value.boardId,
    dryRun: dryRun ?? _$value.dryRun,
    body: body ?? _$value.body,
  );
}

/// The contract `OutgoingNote` of [OutgoingNote].
const _$OutgoingNoteContract = Contract<OutgoingNote>(
  name: 'OutgoingNote',
  schema: ObjectRule(_$OutgoingNoteRead),
  toData: _$OutgoingNoteToData,
);

Checked<OutgoingNote> _$OutgoingNoteRead(ObjectReader f) {
  final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
  final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
  final colour = f.required(
    'colour',
    const Described(Choice(NoteColour.values, wire: _$NoteColourWireName), 'The colour of the note.'),
  );
  final createdAt = f.required('created_at', const Described(Timestamp(), 'The time when the service made the note.'));
  return f.build(
    () => OutgoingNote(id: id.value, title: title.value, colour: colour.value, createdAt: createdAt.value),
  );
}

Object? _$OutgoingNoteToData(OutgoingNote value) => {
  'id': value.id,
  'title': value.title,
  'colour': _$NoteColourWireName(value.colour),
  'created_at': DataTimestamp(value.createdAt),
};

/// The members of [OutgoingNote]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingNoteMembers {
  /// The value as a [OutgoingNote]. Only [OutgoingNote] mixes in this mixin.
  OutgoingNote get _$value => this as OutgoingNote;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingNote &&
          other.id == _$value.id &&
          other.title == _$value.title &&
          other.colour == _$value.colour &&
          other.createdAt == _$value.createdAt;

  @override
  int get hashCode => Object.hashAll([_$value.id, _$value.title, _$value.colour, _$value.createdAt]);

  @override
  String toString() =>
      'OutgoingNote(id: ${_$value.id}, title: ${_$value.title}, colour: ${_$value.colour}, createdAt: ${_$value.createdAt})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingNote copyWith({
    String? id,
    String? title,
    NoteColour? colour,
    DateTime? createdAt,
  }) => OutgoingNote(
    id: id ?? _$value.id,
    title: title ?? _$value.title,
    colour: colour ?? _$value.colour,
    createdAt: createdAt ?? _$value.createdAt,
  );
}

/// The contract `IncomingNoteChange` of [IncomingNoteChange].
const _$IncomingNoteChangeContract = Contract<IncomingNoteChange>(
  name: 'IncomingNoteChange',
  schema: ObjectRule(_$IncomingNoteChangeRead),
  toData: _$IncomingNoteChangeToData,
);

Checked<IncomingNoteChange> _$IncomingNoteChangeRead(ObjectReader f) {
  final title = f.patch(
    'title',
    const Described(NoteRules.title, 'The new title. A note must have a title, so `null` is an issue.'),
  );
  final colour = f.patch(
    'colour',
    const Described(Choice(NoteColour.values, wire: _$NoteColourWireName), 'The new colour. `null` clears it.'),
    clearable: true,
  );
  final latitude = f.patch(
    'latitude',
    const Described(Number(min: -90, max: 90), 'The new latitude. `null` clears it.'),
    clearable: true,
  );
  final longitude = f.patch(
    'longitude',
    const Described(Number(min: -180, max: 180), 'The new longitude. `null` clears it.'),
    clearable: true,
  );
  f.together(const ['latitude', 'longitude']);
  return f.build(
    () => IncomingNoteChange(
      title: title.value,
      colour: colour.value,
      latitude: latitude.value,
      longitude: longitude.value,
    ),
  );
}

Object? _$IncomingNoteChangeToData(IncomingNoteChange value) => {
  ...value.title.entry('title'),
  ...value.colour.entry('colour', toData: (item) => item == null ? null : _$NoteColourWireName(item)),
  ...value.latitude.entry('latitude'),
  ...value.longitude.entry('longitude'),
};

/// The members of [IncomingNoteChange]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingNoteChangeMembers {
  /// The value as a [IncomingNoteChange]. Only [IncomingNoteChange] mixes in this mixin.
  IncomingNoteChange get _$value => this as IncomingNoteChange;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingNoteChange &&
          other.title == _$value.title &&
          other.colour == _$value.colour &&
          other.latitude == _$value.latitude &&
          other.longitude == _$value.longitude;

  @override
  int get hashCode => Object.hashAll([_$value.title, _$value.colour, _$value.latitude, _$value.longitude]);

  @override
  String toString() =>
      'IncomingNoteChange(title: ${_$value.title}, colour: ${_$value.colour}, latitude: ${_$value.latitude}, longitude: ${_$value.longitude})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingNoteChange copyWith({
    Patch<String>? title,
    Patch<NoteColour?>? colour,
    Patch<double?>? latitude,
    Patch<double?>? longitude,
  }) => IncomingNoteChange(
    title: title ?? _$value.title,
    colour: colour ?? _$value.colour,
    latitude: latitude ?? _$value.latitude,
    longitude: longitude ?? _$value.longitude,
  );
}

/// Gives the wire name of a value of [NoteColour].
String _$NoteColourWireName(NoteColour value) => switch (value) {
  NoteColour.yellow => 'light_yellow',
  NoteColour.blue => 'blue',
};

/// The default value of a nullable parameter of `copyWith`: keep the value of the field.
const Object _$keep = Object();
