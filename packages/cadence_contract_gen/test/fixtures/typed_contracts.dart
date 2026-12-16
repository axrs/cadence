// Annotated classes whose rules come from the Dart types. The file `typed_contracts.g.dart` is the output of
// build_runner. Run `dart run build_runner build` in this package to write it again.
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

part 'typed_contracts.g.dart';

/// The stock of an item. One value has a wire name.
enum Availability {
  /// The item is in stock.
  @WireName('in_stock')
  inStock,

  /// The item is sold.
  sold,
}

/// The extra sections of an item.
enum ItemInclude {
  /// The images.
  images,

  /// The stock.
  stock,
}

/// An item in a response, with each type that has a rule.
@OutgoingContract(name: 'OutgoingItem')
final class OutgoingItem with _$OutgoingItemMembers {
  /// Makes the item.
  const OutgoingItem({
    required this.name,
    required this.count,
    required this.ratio,
    required this.live,
    required this.updatedAt,
    required this.image,
    required this.availability,
    required this.tags,
    required this.includes,
    required this.counts,
    required this.times,
    required this.states,
  });

  /// The contract.
  static const contract = _$OutgoingItemContract;

  /// The name.
  final String name;

  /// The count.
  final int count;

  /// The ratio, or `null`.
  final double? ratio;

  /// Whether the item is live.
  final bool live;

  /// The time of the last change.
  @WireKey('updated_at')
  final DateTime updatedAt;

  /// The image, or `null`.
  final Uint8List? image;

  /// The stock.
  final Availability availability;

  /// The tags.
  final List<String> tags;

  /// The extra sections.
  final Set<ItemInclude> includes;

  /// A count for each key.
  final Map<String, int> counts;

  /// The times of the changes.
  final List<DateTime> times;

  /// The stock in each store, or `null`.
  final Map<String, Availability>? states;
}

/// A body whose rules come from the Dart types, with a `@Rule` that narrows one field.
@IncomingBody(name: 'IncomingItem')
final class IncomingItem {
  /// Makes the body.
  const IncomingItem({required this.code, required this.include, required this.when});

  /// The contract.
  static const contract = _$IncomingItemContract;

  /// The code.
  @Rule(TextRule(maxLength: 5))
  final String code;

  /// The extra sections. The default is no section.
  @Default(<ItemInclude>{})
  final Set<ItemInclude> include;

  /// A time, or `null`.
  final DateTime? when;
}

/// A request with a list in the path and a list in a header.
@IncomingRequest(name: 'IncomingCompare')
final class IncomingCompare {
  /// Makes the request.
  const IncomingCompare({required this.ids, this.tags});

  /// The contract.
  static const contract = _$IncomingCompareContract;

  /// The items to compare, for example `/compare/a,b`.
  @Path('ids')
  @Rule(Many(TextRule(minLength: 1), csv: true))
  final List<String> ids;

  /// The tags of the caller, as one header with commas, or `null`.
  @Header('x-tags')
  @Rule(Many(TextRule(), csv: true))
  final List<String>? tags;
}

/// A request whose rules come from the Dart types.
@IncomingRequest(name: 'IncomingListItems')
final class IncomingListItems {
  /// Makes the request.
  const IncomingListItems({required this.storeId, required this.include, required this.since});

  /// The contract.
  static const contract = _$IncomingListItemsContract;

  /// The store.
  @Path('storeId')
  final String storeId;

  /// The extra sections, for example `?include=images,stock`.
  @Query('include', csv: true)
  @Default(<ItemInclude>{})
  final Set<ItemInclude> include;

  /// The time of the oldest change, or `null`.
  @Query('since')
  final DateTime? since;
}
