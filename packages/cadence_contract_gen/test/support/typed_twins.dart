// The hand-written twin of each generated contract in `fixtures/typed_contracts.dart`. Each twin writes the rules
// that the generator finds from the Dart types, and must give the same snapshot as the generated contract.
import 'package:cadence_contract/cadence_contract.dart';

import '../fixtures/typed_contracts.dart';

String _wire(Availability value) => value == .inStock ? 'in_stock' : value.name;

/// The twin of `OutgoingItem.contract`.
const outgoingItem = Contract<OutgoingItem>(name: 'OutgoingItem', schema: ObjectRule(_readItem), toData: _itemData);

Checked<OutgoingItem> _readItem(ObjectReader f) {
  final name = f.required('name', const Described(TextRule(), 'The name.'));
  final count = f.required('count', const Described(Integer(), 'The count.'));
  final ratio = f.nullable('ratio', const Described(Number(), 'The ratio, or `null`.'));
  final live = f.required('live', const Described(Flag(), 'Whether the item is live.'));
  final updatedAt = f.required('updated_at', const Described(Timestamp(), 'The time of the last change.'));
  final image = f.nullable('image', const Described(Bytes(), 'The image, or `null`.'));
  final availability = f.required(
    'availability',
    const Described(Choice(Availability.values, wire: _wire), 'The stock.'),
  );
  final tags = f.required('tags', const Described(Many(TextRule()), 'The tags.'));
  final includes = f.required(
    'includes',
    const Described(Many(Choice(ItemInclude.values), unique: true), 'The extra sections.'),
  );
  final counts = f.required('counts', const Described(MapOf(Integer()), 'A count for each key.'));
  final times = f.required('times', const Described(Many(Timestamp()), 'The times of the changes.'));
  final states = f.nullable(
    'states',
    const Described(MapOf(Choice(Availability.values, wire: _wire)), 'The stock in each store, or `null`.'),
  );
  return f.build(
    () => OutgoingItem(
      name: name.value,
      count: count.value,
      ratio: ratio.value,
      live: live.value,
      updatedAt: updatedAt.value,
      image: image.value,
      availability: availability.value,
      tags: tags.value,
      includes: includes.value.toSet(),
      counts: counts.value,
      times: times.value,
      states: states.value,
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
  final code = f.required('code', const Described(TextRule(maxLength: 5), 'The code.'));
  final include = f.withDefault(
    'include',
    const Described(Many(Choice(ItemInclude.values), unique: true), 'The extra sections. The default is no section.'),
    const <ItemInclude>[],
  );
  final when = f.optional('when', const Described(Timestamp(), 'A time, or `null`.'));
  return f.build(() => IncomingItem(code: code.value, include: include.value.toSet(), when: when.value));
}

Object? _bodyData(IncomingItem i) => {
  'code': i.code,
  'include': [for (final include in i.include) include.name],
  'when': i.when == null ? null : DataTimestamp(i.when!),
};

/// The twin of `IncomingListItems.contract`.
const incomingListItems = RequestContract<IncomingListItems>(name: 'IncomingListItems', read: _readList);

Checked<IncomingListItems> _readList(RequestReader r) {
  final storeId = r.path('storeId', const Described(TextRule(), 'The store.'));
  final include = r.queryOr(
    'include',
    const Described(
      Many(Choice(ItemInclude.values), unique: true, csv: true),
      'The extra sections, for example `?include=images,stock`.',
    ),
    const <ItemInclude>[],
  );
  final since = r.query('since', const Described(Timestamp(), 'The time of the oldest change, or `null`.'));
  return r.build(() => IncomingListItems(storeId: storeId.value, include: include.value.toSet(), since: since.value));
}
