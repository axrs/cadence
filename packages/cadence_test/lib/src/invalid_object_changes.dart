part of 'arbitrary_invalid.dart';

/// Gives the changes of the list [items] out of its size, and the changes of each item.
List<_Change> _list(_Place place, SchemaDescription shape, List<Object?> items) => [
  ..._listSize(place.path, shape.rules, items),
  for (final (index, item) in items.indexed) ..._collect(_inside(place, index), shape.children['item']!, item),
];

/// Gives the changes to a list with one item fewer than `minItems`, and one item more than `maxItems`.
///
/// A list of unique items has no change for `maxItems`. A copy of an item would give a second issue.
List<_Change> _listSize(List<Object> path, SchemaConstraints constraints, List<Object?> items) {
  final unique = constraints.unique || constraints.uniqueBy != null;
  return [
    if (constraints.minItems case final int min when min > 0)
      _Change(
        path,
        change: (_) => items.take(min - 1).toList(),
        kind: TooSmall(Bound(measure: .items, limit: min)),
        what: 'a list with one item fewer than minItems',
      ),
    if (constraints.maxItems case final int max when !unique && items.isNotEmpty)
      _Change(
        path,
        change: (_) => [...items, for (var i = items.length; i <= max; i++) items.first],
        kind: TooLarge(Bound(measure: .items, limit: max)),
        what: 'a list with one item more than maxItems',
      ),
  ];
}

/// The changes of an [object] with the description [shape], and of the values in it.
final class _ObjectChanges {
  _ObjectChanges(this.place, this.shape, this.object) : required = {...shape.rules.required};

  /// The place of the object.
  final _Place place;

  /// The description of the object.
  final SchemaDescription shape;

  /// The object to change.
  final Map<String, Object?> object;

  /// The keys that the object requires.
  final Set<String> required;

  /// Gives each change: the changes of each field, of each group, and a field that is not known.
  List<_Change> all() {
    final groups = togetherGroups(shape.rules);
    final grouped = {for (final group in groups) ...group};
    return [
      for (final MapEntry(:key, value: child) in shape.children.entries)
        ..._field(key, child, grouped: grouped.contains(key)),
      for (final group in groups) ..._group(group),
      if (shape.rules.strict != false) _unknown(),
    ];
  }

  /// Gives the changes of the field [key] with the description [child]: no field, `null`, and the changes of its
  /// value.
  ///
  /// A change of a key of a group also breaks the group, so the schema gives two issues. Thus a key of a group is
  /// [grouped], and it has no change for `Required` and `NullNotAllowed`.
  List<_Change> _field(String key, SchemaDescription child, {required bool grouped}) => [
    if (required.contains(key) && !grouped) ...[
      _without(key, kind: const Required(), what: 'no $key'),
      if (!child.rules.nullable) _withNull(key, kind: const NullNotAllowed(), what: 'null for $key'),
    ],
    if (object.containsKey(key)) ..._collect(_inside(place, key), child, object[key]),
  ];

  /// Gives the changes that break the complete [group]: remove one key, or give `null` to one key.
  ///
  /// The issue is `Inconsistent` at the key. A key that is required, or a `null` for a key that is not nullable,
  /// gives a second issue. Thus the function does not change these keys.
  List<_Change> _group(List<String> group) {
    if (!group.every(object.containsKey)) return const [];
    final kind = Inconsistent([...group], 'together');
    final values = group.every((key) => object[key] != null);
    final names = group.join(', ');
    return [
      for (final key in group)
        if (!required.contains(key)) ...[
          _without(key, kind: kind, what: 'no $key of the group $names'),
          if (values && _nullable(key)) _withNull(key, kind: kind, what: 'null for $key of the group $names'),
        ],
    ];
  }

  /// Whether the description of the field [key] allows `null`.
  bool _nullable(String key) => shape.children[key]?.rules.nullable ?? false;

  /// Gives the change that removes the field [key].
  _Change _without(String key, {required IssueKind kind, required String what}) => _Change(
    place.path,
    change: (value) => {...value! as Map<String, Object?>}..remove(key),
    kind: kind,
    what: what,
    issueAt: [key],
  );

  /// Gives the change that gives `null` to the field [key].
  _Change _withNull(String key, {required IssueKind kind, required String what}) => _Change(
    place.path,
    change: (value) => {...value! as Map<String, Object?>, key: null},
    kind: kind,
    what: what,
    issueAt: [key],
  );

  /// Gives the change that adds a field that is not known.
  _Change _unknown() {
    const unknown = 'zz_unknown_field';
    return _Change(
      place.path,
      change: (value) => {...value! as Map<String, Object?>, unknown: 1},
      kind: const UnknownField(unknown),
      what: 'a field that is not known',
      issueAt: [unknown],
    );
  }
}

/// Gives the changes of a union: a discriminator that is not a variant, and the changes of the fields of the variant.
List<_Change> _union(_Place place, SchemaDescription shape, Map<String, Object?> object) {
  final constraints = shape.rules;
  final discriminator = constraints.discriminator!;
  final variant = shape.children[object[discriminator]];
  final closed = !constraints.acceptsUnknown && !constraints.tryEach;
  return [
    if (closed)
      _Change(
        place.path,
        change: (value) => {...value! as Map<String, Object?>, discriminator: 'zz_unknown_variant'},
        kind: NotOneOf(shape.children.keys.toList()),
        what: 'a discriminator that is not a variant',
        issueAt: [discriminator],
      ),
    if (variant != null && !constraints.keepsFailures)
      ..._ObjectChanges(place, variant, {...object}..remove(discriminator)).all(),
  ];
}
