// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'typed_contracts.dart';

/// The contract `OutgoingItem` of [OutgoingItem].
const _$OutgoingItemContract = Contract<OutgoingItem>(
  name: 'OutgoingItem',
  schema: ObjectRule(_$OutgoingItemRead),
  toData: _$OutgoingItemToData,
);

Checked<OutgoingItem> _$OutgoingItemRead(ObjectReader f) {
  final name = f.required('name', const Described(TextRule(), 'The name.'));
  final count = f.required('count', const Described(Integer(), 'The count.'));
  final ratio = f.nullable('ratio', const Described(Number(), 'The ratio, or `null`.'));
  final live = f.required('live', const Described(Flag(), 'Whether the item is live.'));
  final updatedAt = f.required('updated_at', const Described(Timestamp(), 'The time of the last change.'));
  final image = f.nullable('image', const Described(Bytes(), 'The image, or `null`.'));
  final availability = f.required(
    'availability',
    const Described(Choice(Availability.values, wire: _$AvailabilityWireName), 'The stock.'),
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
    const Described(
      MapOf(Choice(Availability.values, wire: _$AvailabilityWireName)),
      'The stock in each store, or `null`.',
    ),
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

/// The members of [OutgoingItem]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingItemMembers {
  /// The value as a [OutgoingItem]. Only [OutgoingItem] mixes in this mixin.
  OutgoingItem get _$value => this as OutgoingItem;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingItem &&
          other.name == _$value.name &&
          other.count == _$value.count &&
          other.ratio == _$value.ratio &&
          other.live == _$value.live &&
          other.updatedAt == _$value.updatedAt &&
          ValueEquality.equals(other.image, _$value.image) &&
          other.availability == _$value.availability &&
          ValueEquality.equals(other.tags, _$value.tags) &&
          ValueEquality.equals(other.includes, _$value.includes) &&
          ValueEquality.equals(other.counts, _$value.counts) &&
          ValueEquality.equals(other.times, _$value.times) &&
          ValueEquality.equals(other.states, _$value.states);

  @override
  int get hashCode => Object.hashAll([
    _$value.name,
    _$value.count,
    _$value.ratio,
    _$value.live,
    _$value.updatedAt,
    ValueEquality.hash(_$value.image),
    _$value.availability,
    ValueEquality.hash(_$value.tags),
    ValueEquality.hash(_$value.includes),
    ValueEquality.hash(_$value.counts),
    ValueEquality.hash(_$value.times),
    ValueEquality.hash(_$value.states),
  ]);

  @override
  String toString() =>
      'OutgoingItem(name: ${_$value.name}, count: ${_$value.count}, ratio: ${_$value.ratio}, live: ${_$value.live}, updatedAt: ${_$value.updatedAt}, image: ${_$value.image}, availability: ${_$value.availability}, tags: ${_$value.tags}, includes: ${_$value.includes}, counts: ${_$value.counts}, times: ${_$value.times}, states: ${_$value.states})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingItem copyWith({
    String? name,
    int? count,
    Object? ratio = _$keep,
    bool? live,
    DateTime? updatedAt,
    Object? image = _$keep,
    Availability? availability,
    List<String>? tags,
    Set<ItemInclude>? includes,
    Map<String, int>? counts,
    List<DateTime>? times,
    Object? states = _$keep,
  }) => OutgoingItem(
    name: name ?? _$value.name,
    count: count ?? _$value.count,
    ratio: identical(ratio, _$keep) ? _$value.ratio : ratio as double?,
    live: live ?? _$value.live,
    updatedAt: updatedAt ?? _$value.updatedAt,
    image: identical(image, _$keep) ? _$value.image : image as Uint8List?,
    availability: availability ?? _$value.availability,
    tags: tags ?? _$value.tags,
    includes: includes ?? _$value.includes,
    counts: counts ?? _$value.counts,
    times: times ?? _$value.times,
    states: identical(states, _$keep) ? _$value.states : states as Map<String, Availability>?,
  );
}

/// The contract `IncomingItem` of [IncomingItem].
const _$IncomingItemContract = Contract<IncomingItem>(
  name: 'IncomingItem',
  schema: ObjectRule(_$IncomingItemRead),
  toData: _$IncomingItemToData,
);

Checked<IncomingItem> _$IncomingItemRead(ObjectReader f) {
  final code = f.required('code', const Described(TextRule(maxLength: 5), 'The code.'));
  final include = f.withDefault(
    'include',
    const Described(Many(Choice(ItemInclude.values), unique: true), 'The extra sections. The default is no section.'),
    const <ItemInclude>{}.toList(),
  );
  final when = f.optional('when', const Described(Timestamp(), 'A time, or `null`.'));
  return f.build(() => IncomingItem(code: code.value, include: include.value.toSet(), when: when.value));
}

Object? _$IncomingItemToData(IncomingItem value) => {
  'code': value.code,
  'include': value.include.map((item) => item.name).toList(),
  'when': value.when == null ? null : DataTimestamp(value.when!),
};

/// The members of [IncomingItem]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingItemMembers {
  /// The value as a [IncomingItem]. Only [IncomingItem] mixes in this mixin.
  IncomingItem get _$value => this as IncomingItem;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingItem &&
          other.code == _$value.code &&
          ValueEquality.equals(other.include, _$value.include) &&
          other.when == _$value.when;

  @override
  int get hashCode => Object.hashAll([_$value.code, ValueEquality.hash(_$value.include), _$value.when]);

  @override
  String toString() => 'IncomingItem(code: ${_$value.code}, include: ${_$value.include}, when: ${_$value.when})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingItem copyWith({
    String? code,
    Set<ItemInclude>? include,
    Object? when = _$keep,
  }) => IncomingItem(
    code: code ?? _$value.code,
    include: include ?? _$value.include,
    when: identical(when, _$keep) ? _$value.when : when as DateTime?,
  );
}

/// The request contract `IncomingCompare` of [IncomingCompare].
const _$IncomingCompareContract = RequestContract<IncomingCompare>(
  name: 'IncomingCompare',
  read: _$IncomingCompareRead,
  toRequest: _$IncomingCompareToRequest,
);

Checked<IncomingCompare> _$IncomingCompareRead(RequestReader r) {
  final ids = r.path(
    'ids',
    const Described(Many(TextRule(minLength: 1), csv: true), 'The items to compare, for example `/compare/a,b`.'),
  );
  final tags = r.header(
    'x-tags',
    const Described(Many(TextRule(), csv: true), 'The tags of the caller, as one header with commas, or `null`.'),
  );
  return r.build(() => IncomingCompare(ids: ids.value, tags: tags.value));
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingCompareToRequest(IncomingCompare value) => ClientRequestParts(
  path: {
    'ids': ?RequestText.csv(value.ids),
  },
  headers: {
    'x-tags': ?RequestText.csv(value.tags),
  },
);

/// The members of [IncomingCompare]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingCompareMembers {
  /// The value as a [IncomingCompare]. Only [IncomingCompare] mixes in this mixin.
  IncomingCompare get _$value => this as IncomingCompare;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingCompare &&
          ValueEquality.equals(other.ids, _$value.ids) &&
          ValueEquality.equals(other.tags, _$value.tags);

  @override
  int get hashCode => Object.hashAll([ValueEquality.hash(_$value.ids), ValueEquality.hash(_$value.tags)]);

  @override
  String toString() => 'IncomingCompare(ids: ${_$value.ids}, tags: ${_$value.tags})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingCompare copyWith({
    List<String>? ids,
    Object? tags = _$keep,
  }) => IncomingCompare(
    ids: ids ?? _$value.ids,
    tags: identical(tags, _$keep) ? _$value.tags : tags as List<String>?,
  );
}

/// The request contract `IncomingListItems` of [IncomingListItems].
const _$IncomingListItemsContract = RequestContract<IncomingListItems>(
  name: 'IncomingListItems',
  read: _$IncomingListItemsRead,
  toRequest: _$IncomingListItemsToRequest,
);

Checked<IncomingListItems> _$IncomingListItemsRead(RequestReader r) {
  final storeId = r.path('storeId', const Described(TextRule(), 'The store.'));
  final include = r.queryOr(
    'include',
    const Described(
      Many(Choice(ItemInclude.values), unique: true, csv: true),
      'The extra sections, for example `?include=images,stock`.',
    ),
    const <ItemInclude>{}.toList(),
  );
  final since = r.query('since', const Described(Timestamp(), 'The time of the oldest change, or `null`.'));
  return r.build(() => IncomingListItems(storeId: storeId.value, include: include.value.toSet(), since: since.value));
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingListItemsToRequest(IncomingListItems value) => ClientRequestParts(
  path: {
    'storeId': RequestText.of(value.storeId)!,
  },
  query: {
    'include': ?RequestText.query(value.include.map((item) => item.name).toList(), csv: true),
    'since': ?RequestText.query(value.since == null ? null : DataTimestamp(value.since!)),
  },
);

/// The members of [IncomingListItems]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingListItemsMembers {
  /// The value as a [IncomingListItems]. Only [IncomingListItems] mixes in this mixin.
  IncomingListItems get _$value => this as IncomingListItems;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingListItems &&
          other.storeId == _$value.storeId &&
          ValueEquality.equals(other.include, _$value.include) &&
          other.since == _$value.since;

  @override
  int get hashCode => Object.hashAll([_$value.storeId, ValueEquality.hash(_$value.include), _$value.since]);

  @override
  String toString() =>
      'IncomingListItems(storeId: ${_$value.storeId}, include: ${_$value.include}, since: ${_$value.since})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingListItems copyWith({
    String? storeId,
    Set<ItemInclude>? include,
    Object? since = _$keep,
  }) => IncomingListItems(
    storeId: storeId ?? _$value.storeId,
    include: include ?? _$value.include,
    since: identical(since, _$keep) ? _$value.since : since as DateTime?,
  );
}

/// Gives the wire name of a value of [Availability].
String _$AvailabilityWireName(Availability value) => switch (value) {
  Availability.inStock => 'in_stock',
  Availability.sold => 'sold',
};

/// The default value of a nullable parameter of `copyWith`: keep the value of the field.
const Object _$keep = Object();
