// GENERATED CODE. Do not change this file. Run build_runner to write it again.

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
