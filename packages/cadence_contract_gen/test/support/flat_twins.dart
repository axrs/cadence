// The hand-written twin of each generated contract in `fixtures/flat_contracts.dart`. Each twin uses only the
// public runtime API, and must give the same snapshot as the generated contract.
import 'package:cadence_contract/cadence_contract.dart';

import '../fixtures/flat_contracts.dart';

/// The twin of `OutgoingPrice.contract`.
const outgoingPrice = Contract<OutgoingPrice>(
  name: 'OutgoingPrice',
  schema: ObjectRule(_readPrice),
  toData: _priceData,
);

Checked<OutgoingPrice> _readPrice(ObjectReader f) {
  final amount = f.required(
    'amount',
    const Described(TextRule(pattern: r'^\d+\.\d{2}$', patternName: 'amount'), 'The amount.'),
  );
  final currency = f.required('currency_code', const Described(TextRule(minLength: 3, maxLength: 3), 'The currency.'));
  final note = f.nullable('note', const Described(NoteRules.title, 'A note, or `null`.'));
  final count = f.required('count', const Described(Integer(min: 0), 'The count.'));
  return f.build(
    () => OutgoingPrice(amount: amount.value, currency: currency.value, note: note.value, count: count.value),
  );
}

Object? _priceData(OutgoingPrice p) => {
  'amount': p.amount,
  'currency_code': p.currency,
  'note': p.note,
  'count': p.count,
};

/// The twin of `IncomingNote.contract`.
const incomingNote = Contract<IncomingNote>(name: 'IncomingNote', schema: ObjectRule(_readNote), toData: _noteData);

Checked<IncomingNote> _readNote(ObjectReader f) {
  final title = f.required('title', const Described(NoteRules.title, 'The title.'));
  final quantity = f.withDefault(
    'quantity',
    const Described(Integer(min: 1, max: 99), 'The quantity. The default is 1.'),
    1,
  );
  final parent = f.nullable(
    'parent',
    const Described(TextRule(), 'The parent. The key must be present, and the value can be `null`.'),
  );
  final comment = f.optional('comment', const Described(TextRule(maxLength: 500), 'A comment. The key can be absent.'));
  final secret = f.optional('secret', const TextRule().sensitive().described('A secret value.'));
  final note = f.build(
    () => IncomingNote(
      title.value,
      quantity: quantity.value,
      parent: parent.value,
      comment: comment.value,
      secret: secret.value,
    ),
  );
  return note.andThen((n) => IncomingNote.quantityFitsTitle(n).map((_) => n));
}

Object? _noteData(IncomingNote n) => {
  'title': n.title,
  'quantity': n.quantity,
  'parent': n.parent,
  'comment': n.comment,
  'secret': n.secret,
};

/// The twin of `IncomingPing.contract`.
const incomingPing = Contract<IncomingPing>(
  name: 'IncomingPing',
  schema: ObjectRule(_readPing, strict: false),
  toData: _pingData,
);

Checked<IncomingPing> _readPing(ObjectReader f) {
  final id = f.required('id', const Described(TextRule(), 'The id.'));
  final live = f.required('live', const Described(Flag(), 'Whether the event is live.'));
  return f.build(() => IncomingPing(id: id.value, live: live.value));
}

Object? _pingData(IncomingPing p) => {'id': p.id, 'live': p.live};

/// The twin of `PriceRow.contract`.
const priceRow = Contract<PriceRow>(name: 'PriceRow', schema: ObjectRule(_readRow, strict: false), toData: _rowData);

Checked<PriceRow> _readRow(ObjectReader f) {
  final id = f.required('id', const Described(TextRule(), 'The id.'));
  final priceMinor = f.required('price_minor', const Described(Integer(min: 0), 'The price in minor units.'));
  final ratio = f.nullable('ratio', const Described(Number(), 'The ratio, or `null`.'));
  return f.build(() => PriceRow(id: id.value, priceMinor: priceMinor.value, ratio: ratio.value));
}

Object? _rowData(PriceRow r) => {'id': r.id, 'price_minor': r.priceMinor, 'ratio': r.ratio};

/// The twin of `IncomingUpdateNote.contract`.
const incomingUpdateNote = RequestContract<IncomingUpdateNote>(
  name: 'IncomingUpdateNote',
  body: .required,
  read: _readUpdate,
);

Checked<IncomingUpdateNote> _readUpdate(RequestReader r) {
  final noteId = r.path('noteId', const Described(TextRule(), 'The note.'));
  final limit = r.queryOr('limit', const Described(Integer(min: 1, max: 100), 'The limit. The default is 20.'), 20);
  final search = r.query('q', const Described(TextRule(), 'A search text, or `null`.'));
  final ifMatch = r.header('if-match', const Described(TextRule(), 'The value of `If-Match`, or `null`.'));
  final session = r.cookie('session', const Described(TextRule(), 'The session cookie, or `null`.'));
  final body = r.body(const Described(MapOf(TextRule()), 'The body.'));
  return r.build(
    () => IncomingUpdateNote(
      noteId: noteId.value,
      limit: limit.value,
      search: search.value,
      ifMatch: ifMatch.value,
      session: session.value,
      body: body.value,
    ),
  );
}
