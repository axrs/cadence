// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'flat_contracts.dart';

/// The contract `OutgoingPrice` of [OutgoingPrice].
const _$OutgoingPriceContract = Contract<OutgoingPrice>(
  name: 'OutgoingPrice',
  schema: ObjectRule(_$OutgoingPriceRead),
  toData: _$OutgoingPriceToData,
);

Checked<OutgoingPrice> _$OutgoingPriceRead(ObjectReader f) {
  final amount = f.required('amount', const TextRule(pattern: r'^\d+\.\d{2}$', patternName: 'amount'));
  final currency = f.required('currency_code', const TextRule(minLength: 3, maxLength: 3));
  final note = f.nullable('note', NoteRules.title);
  final count = f.required('count', const Integer(min: 0));
  return f.build(() => OutgoingPrice(amount: amount(), currency: currency(), note: note(), count: count()));
}

Object? _$OutgoingPriceToData(OutgoingPrice value) => {
  'amount': value.amount,
  'currency_code': value.currency,
  'note': value.note,
  'count': value.count,
};

/// The members of [OutgoingPrice]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingPriceMembers {
  /// The value as a [OutgoingPrice]. Only [OutgoingPrice] mixes in this mixin.
  OutgoingPrice get _$value => this as OutgoingPrice;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingPrice &&
          other.amount == _$value.amount &&
          other.currency == _$value.currency &&
          other.note == _$value.note &&
          other.count == _$value.count;

  @override
  int get hashCode => Object.hashAll([_$value.amount, _$value.currency, _$value.note, _$value.count]);

  @override
  String toString() =>
      'OutgoingPrice(amount: ${_$value.amount}, currency: ${_$value.currency}, note: ${_$value.note}, count: ${_$value.count})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingPrice copyWith({
    String? amount,
    String? currency,
    Object? note = _$keep,
    int? count,
  }) => OutgoingPrice(
    amount: amount ?? _$value.amount,
    currency: currency ?? _$value.currency,
    note: identical(note, _$keep) ? _$value.note : note as String?,
    count: count ?? _$value.count,
  );
}

/// The contract `IncomingNote` of [IncomingNote].
const _$IncomingNoteContract = Contract<IncomingNote>(
  name: 'IncomingNote',
  schema: ObjectRule(_$IncomingNoteRead),
  toData: _$IncomingNoteToData,
);

Checked<IncomingNote> _$IncomingNoteRead(ObjectReader f) {
  final title = f.required('title', NoteRules.title);
  final quantity = f.withDefault('quantity', const Integer(min: 1, max: 99), 1);
  final parent = f.nullable('parent', const TextRule());
  final comment = f.optional('comment', const TextRule(maxLength: 500));
  final secret = f.optional('secret', const SensitiveField(TextRule()));
  return f
      .build(() => IncomingNote(title(), quantity: quantity(), parent: parent(), comment: comment(), secret: secret()))
      .andThen((value) => Checked.every([IncomingNote.quantityFitsTitle(value)]).map((_) => value));
}

Object? _$IncomingNoteToData(IncomingNote value) => {
  'title': value.title,
  'quantity': value.quantity,
  'parent': value.parent,
  'comment': value.comment,
  'secret': value.secret,
};

/// The members of [IncomingNote]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingNoteMembers {
  /// The value as a [IncomingNote]. Only [IncomingNote] mixes in this mixin.
  IncomingNote get _$value => this as IncomingNote;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingNote &&
          other.title == _$value.title &&
          other.quantity == _$value.quantity &&
          other.parent == _$value.parent &&
          other.comment == _$value.comment &&
          other.secret == _$value.secret;

  @override
  int get hashCode =>
      Object.hashAll([_$value.title, _$value.quantity, _$value.parent, _$value.comment, _$value.secret]);

  @override
  String toString() =>
      'IncomingNote(title: ${_$value.title}, quantity: ${_$value.quantity}, parent: ${_$value.parent}, comment: ${_$value.comment}, secret: <redacted>)';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingNote copyWith({
    String? title,
    int? quantity,
    Object? parent = _$keep,
    Object? comment = _$keep,
    Object? secret = _$keep,
  }) => IncomingNote(
    title ?? _$value.title,
    quantity: quantity ?? _$value.quantity,
    parent: identical(parent, _$keep) ? _$value.parent : parent as String?,
    comment: identical(comment, _$keep) ? _$value.comment : comment as String?,
    secret: identical(secret, _$keep) ? _$value.secret : secret as String?,
  );
}

/// The contract `IncomingPing` of [IncomingPing].
const _$IncomingPingContract = Contract<IncomingPing>(
  name: 'IncomingPing',
  schema: ObjectRule(_$IncomingPingRead, strict: false),
  toData: _$IncomingPingToData,
);

Checked<IncomingPing> _$IncomingPingRead(ObjectReader f) {
  final id = f.required('id', const TextRule());
  final live = f.required('live', const Flag());
  return f.build(() => IncomingPing(id: id(), live: live()));
}

Object? _$IncomingPingToData(IncomingPing value) => {
  'id': value.id,
  'live': value.live,
};

/// The members of [IncomingPing]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingPingMembers {
  /// The value as a [IncomingPing]. Only [IncomingPing] mixes in this mixin.
  IncomingPing get _$value => this as IncomingPing;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is IncomingPing && other.id == _$value.id && other.live == _$value.live;

  @override
  int get hashCode => Object.hashAll([_$value.id, _$value.live]);

  @override
  String toString() => 'IncomingPing(id: ${_$value.id}, live: ${_$value.live})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingPing copyWith({
    String? id,
    bool? live,
  }) => IncomingPing(
    id: id ?? _$value.id,
    live: live ?? _$value.live,
  );
}

/// The contract `PriceRow` of [PriceRow].
const _$PriceRowContract = Contract<PriceRow>(
  name: 'PriceRow',
  schema: ObjectRule(_$PriceRowRead, strict: false),
  toData: _$PriceRowToData,
);

Checked<PriceRow> _$PriceRowRead(ObjectReader f) {
  final id = f.required('id', const TextRule());
  final priceMinor = f.required('price_minor', const Integer(min: 0));
  final ratio = f.nullable('ratio', const Number());
  return f.build(() => PriceRow(id: id(), priceMinor: priceMinor(), ratio: ratio()));
}

Object? _$PriceRowToData(PriceRow value) => {
  'id': value.id,
  'price_minor': value.priceMinor,
  'ratio': value.ratio,
};

/// The members of [PriceRow]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$PriceRowMembers {
  /// The value as a [PriceRow]. Only [PriceRow] mixes in this mixin.
  PriceRow get _$value => this as PriceRow;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PriceRow &&
          other.id == _$value.id &&
          other.priceMinor == _$value.priceMinor &&
          other.ratio == _$value.ratio;

  @override
  int get hashCode => Object.hashAll([_$value.id, _$value.priceMinor, _$value.ratio]);

  @override
  String toString() => 'PriceRow(id: ${_$value.id}, priceMinor: ${_$value.priceMinor}, ratio: ${_$value.ratio})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  PriceRow copyWith({
    String? id,
    int? priceMinor,
    Object? ratio = _$keep,
  }) => PriceRow(
    id: id ?? _$value.id,
    priceMinor: priceMinor ?? _$value.priceMinor,
    ratio: identical(ratio, _$keep) ? _$value.ratio : ratio as double?,
  );
}

/// The request contract `IncomingUpdateNote` of [IncomingUpdateNote].
const _$IncomingUpdateNoteContract = RequestContract<IncomingUpdateNote>(
  name: 'IncomingUpdateNote',
  read: _$IncomingUpdateNoteRead,
  body: BodyRule.required,
);

Checked<IncomingUpdateNote> _$IncomingUpdateNoteRead(RequestReader r) {
  final noteId = r.path('noteId', const TextRule());
  final limit = r.queryOr('limit', const Integer(min: 1, max: 100), 20);
  final search = r.query('q', const TextRule());
  final ifMatch = r.header('if-match', const TextRule());
  final session = r.cookie('session', const TextRule());
  final body = r.body(const MapOf(TextRule()));
  return r.build(
    () => IncomingUpdateNote(
      noteId: noteId(),
      limit: limit(),
      search: search(),
      ifMatch: ifMatch(),
      session: session(),
      body: body(),
    ),
  );
}

/// The members of [IncomingUpdateNote]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingUpdateNoteMembers {
  /// The value as a [IncomingUpdateNote]. Only [IncomingUpdateNote] mixes in this mixin.
  IncomingUpdateNote get _$value => this as IncomingUpdateNote;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingUpdateNote &&
          other.noteId == _$value.noteId &&
          other.limit == _$value.limit &&
          other.search == _$value.search &&
          other.ifMatch == _$value.ifMatch &&
          other.session == _$value.session &&
          ValueEquality.equals(other.body, _$value.body);

  @override
  int get hashCode => Object.hashAll([
    _$value.noteId,
    _$value.limit,
    _$value.search,
    _$value.ifMatch,
    _$value.session,
    ValueEquality.hash(_$value.body),
  ]);

  @override
  String toString() =>
      'IncomingUpdateNote(noteId: ${_$value.noteId}, limit: ${_$value.limit}, search: ${_$value.search}, ifMatch: ${_$value.ifMatch}, session: ${_$value.session}, body: ${_$value.body})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingUpdateNote copyWith({
    String? noteId,
    int? limit,
    Object? search = _$keep,
    Object? ifMatch = _$keep,
    Object? session = _$keep,
    Map<String, String>? body,
  }) => IncomingUpdateNote(
    noteId: noteId ?? _$value.noteId,
    limit: limit ?? _$value.limit,
    search: identical(search, _$keep) ? _$value.search : search as String?,
    ifMatch: identical(ifMatch, _$keep) ? _$value.ifMatch : ifMatch as String?,
    session: identical(session, _$keep) ? _$value.session : session as String?,
    body: body ?? _$value.body,
  );
}

/// The default value of a nullable parameter of `copyWith`: keep the value of the field.
const Object _$keep = Object();
