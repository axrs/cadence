// GENERATED CODE. Do not change this file. Run build_runner to write it again.

part of 'typed_contracts.dart';

/// The contract `OutgoingItem` of [OutgoingItem].
const _$OutgoingItemContract = Contract<OutgoingItem>(
  name: 'OutgoingItem',
  schema: ObjectRule(_$OutgoingItemRead),
  toData: _$OutgoingItemToData,
);

Checked<OutgoingItem> _$OutgoingItemRead(ObjectReader f) {
  final name = f.required('name', const TextRule());
  final count = f.required('count', const Integer());
  final ratio = f.nullable('ratio', const Number());
  final live = f.required('live', const Flag());
  final updatedAt = f.required('updated_at', const Timestamp());
  final image = f.nullable('image', const Bytes());
  final availability = f.required('availability', const Choice(Availability.values, wire: _$AvailabilityWireName));
  final tags = f.required('tags', const Many(TextRule()));
  final includes = f.required('includes', const Many(Choice(ItemInclude.values), unique: true));
  final counts = f.required('counts', const MapOf(Integer()));
  final times = f.required('times', const Many(Timestamp()));
  final states = f.nullable('states', const MapOf(Choice(Availability.values, wire: _$AvailabilityWireName)));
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

Object? _$OutgoingItemToData(OutgoingItem value) => {
  'name': value.name,
  'count': value.count,
  'ratio': value.ratio,
  'live': value.live,
  'updated_at': DataTimestamp(value.updatedAt),
  'image': value.image == null ? null : DataBytes(value.image!),
  'availability': _$AvailabilityWireName(value.availability),
  'tags': value.tags,
  'includes': value.includes.map((item) => item.name).toList(),
  'counts': value.counts,
  'times': value.times.map((item) => DataTimestamp(item)).toList(),
  'states': value.states?.map((key, item) => MapEntry(key, _$AvailabilityWireName(item))),
};

/// The contract `IncomingItem` of [IncomingItem].
const _$IncomingItemContract = Contract<IncomingItem>(
  name: 'IncomingItem',
  schema: ObjectRule(_$IncomingItemRead),
  toData: _$IncomingItemToData,
);

Checked<IncomingItem> _$IncomingItemRead(ObjectReader f) {
  final code = f.required('code', const TextRule(maxLength: 5));
  final include = f.withDefault(
    'include',
    const Many(Choice(ItemInclude.values), unique: true),
    const <ItemInclude>{}.toList(),
  );
  final when = f.optional('when', const Timestamp());
  return f.build(() => IncomingItem(code: code(), include: include().toSet(), when: when()));
}

Object? _$IncomingItemToData(IncomingItem value) => {
  'code': value.code,
  'include': value.include.map((item) => item.name).toList(),
  'when': value.when == null ? null : DataTimestamp(value.when!),
};

/// The request contract `IncomingListItems` of [IncomingListItems].
const _$IncomingListItemsContract = RequestContract<IncomingListItems>(
  name: 'IncomingListItems',
  read: _$IncomingListItemsRead,
);

Checked<IncomingListItems> _$IncomingListItemsRead(RequestReader r) {
  final storeId = r.path('storeId', const TextRule());
  final include = r.queryOr(
    'include',
    const Many(Choice(ItemInclude.values), unique: true, csv: true),
    const <ItemInclude>{}.toList(),
  );
  final since = r.query('since', const Timestamp());
  return r.build(() => IncomingListItems(storeId: storeId(), include: include().toSet(), since: since()));
}

/// Gives the wire name of a value of [Availability].
String _$AvailabilityWireName(Availability value) => switch (value) {
  Availability.inStock => 'in_stock',
  Availability.sold => 'sold',
};
