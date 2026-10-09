// The hand-written twin of each generated contract in `fixtures/typed_contracts.dart`. Each twin writes the rules
// that the generator finds from the Dart types, and must give the same snapshot as the generated contract.
import 'package:cadence_contract/cadence_contract.dart';

import '../fixtures/typed_contracts.dart';

String _wire(Availability value) => value == Availability.inStock ? 'in_stock' : value.name;

/// The twin of `OutgoingItem.contract`.
const outgoingItem = Contract<OutgoingItem>(name: 'OutgoingItem', schema: ObjectRule(_readItem), toData: _itemData);

Checked<OutgoingItem> _readItem(ObjectReader f) {
  final name = f.required('name', const TextRule());
  final count = f.required('count', const Integer());
  final ratio = f.nullable('ratio', const Number());
  final live = f.required('live', const Flag());
  final updatedAt = f.required('updated_at', const Timestamp());
  final image = f.nullable('image', const Bytes());
  final availability = f.required('availability', const Choice(Availability.values, wire: _wire));
  final tags = f.required('tags', const Many(TextRule()));
  final includes = f.required('includes', const Many(Choice(ItemInclude.values), unique: true));
  final counts = f.required('counts', const MapOf(Integer()));
  final times = f.required('times', const Many(Timestamp()));
  final states = f.nullable('states', const MapOf(Choice(Availability.values, wire: _wire)));
  return f.build(
    () => OutgoingItem(
      name: name(),
      count: count(),
      ratio: ratio(),
      live: live(),
      updatedAt: updatedAt(),
      image: image(),
      availability: availability(),
      tags: tags(),
      includes: includes().toSet(),
      counts: counts(),
      times: times(),
      states: states(),
    ),
  );
}

Object? _itemData(OutgoingItem i) => {
  'name': i.name,
  'count': i.count,
  'ratio': i.ratio,
  'live': i.live,
  'updated_at': DataTimestamp(i.updatedAt),
  'image': i.image == null ? null : DataBytes(i.image!),
  'availability': _wire(i.availability),
  'tags': i.tags,
  'includes': [for (final include in i.includes) include.name],
  'counts': i.counts,
  'times': [for (final time in i.times) DataTimestamp(time)],
  'states': i.states?.map((key, state) => MapEntry(key, _wire(state))),
};

/// The twin of `IncomingItem.contract`.
const incomingItem = Contract<IncomingItem>(name: 'IncomingItem', schema: ObjectRule(_readBody), toData: _bodyData);

Checked<IncomingItem> _readBody(ObjectReader f) {
  final code = f.required('code', const TextRule(maxLength: 5));
  final include = f.withDefault('include', const Many(Choice(ItemInclude.values), unique: true), const <ItemInclude>[]);
  final when = f.optional('when', const Timestamp());
  return f.build(() => IncomingItem(code: code(), include: include().toSet(), when: when()));
}

Object? _bodyData(IncomingItem i) => {
  'code': i.code,
  'include': [for (final include in i.include) include.name],
  'when': i.when == null ? null : DataTimestamp(i.when!),
};

/// The twin of `IncomingListItems.contract`.
const incomingListItems = RequestContract<IncomingListItems>(name: 'IncomingListItems', read: _readList);

Checked<IncomingListItems> _readList(RequestReader r) {
  final storeId = r.path('storeId', const TextRule());
  final include = r.queryOr(
    'include',
    const Many(Choice(ItemInclude.values), unique: true, csv: true),
    const <ItemInclude>[],
  );
  final since = r.query('since', const Timestamp());
  return r.build(() => IncomingListItems(storeId: storeId(), include: include().toSet(), since: since()));
}
