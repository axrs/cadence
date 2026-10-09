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
  final amount = f.required('amount', const TextRule(pattern: r'^\d+\.\d{2}$', patternName: 'amount'));
  final currency = f.required('currency_code', const TextRule(minLength: 3, maxLength: 3));
  final note = f.nullable('note', NoteRules.title);
  final count = f.required('count', const Integer(min: 0));
  return f.build(() => OutgoingPrice(amount: amount(), currency: currency(), note: note(), count: count()));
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
  final title = f.required('title', NoteRules.title);
  final quantity = f.withDefault('quantity', const Integer(min: 1, max: 99), 1);
  final parent = f.nullable('parent', const TextRule());
  final comment = f.optional('comment', const TextRule(maxLength: 500));
  final secret = f.optional('secret', const TextRule().sensitive());
  final note = f.build(
    () => IncomingNote(title(), quantity: quantity(), parent: parent(), comment: comment(), secret: secret()),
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
  final id = f.required('id', const TextRule());
  final live = f.required('live', const Flag());
  return f.build(() => IncomingPing(id: id(), live: live()));
}

Object? _pingData(IncomingPing p) => {'id': p.id, 'live': p.live};

/// The twin of `PriceRow.contract`.
const priceRow = Contract<PriceRow>(name: 'PriceRow', schema: ObjectRule(_readRow, strict: false), toData: _rowData);

Checked<PriceRow> _readRow(ObjectReader f) {
  final id = f.required('id', const TextRule());
  final priceMinor = f.required('price_minor', const Integer(min: 0));
  final ratio = f.nullable('ratio', const Number());
  return f.build(() => PriceRow(id: id(), priceMinor: priceMinor(), ratio: ratio()));
}

Object? _rowData(PriceRow r) => {'id': r.id, 'price_minor': r.priceMinor, 'ratio': r.ratio};

/// The twin of `IncomingUpdateNote.contract`.
const incomingUpdateNote = RequestContract<IncomingUpdateNote>(
  name: 'IncomingUpdateNote',
  body: BodyRule.required,
  read: _readUpdate,
);

Checked<IncomingUpdateNote> _readUpdate(RequestReader r) {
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
