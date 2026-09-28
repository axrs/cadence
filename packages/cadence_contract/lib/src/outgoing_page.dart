/// A page of a list: the result of a store, and the contract of the response.
library;

import 'checked.dart';
import 'contract.dart';
import 'request/paging.dart';
import 'rules/many.dart';
import 'rules/number_rules.dart';
import 'rules/object_rule.dart';
import 'rules/text_rule.dart';

/// A page that a store gives: the [items], the [request] of the page, and the sort values of the boundary rows.
///
/// The [next] keys are the sort values of the last item, or `null` on the last page. The [prev] keys are the sort
/// values of the first item, or `null` on the first page. The engine signs them as cursors.
final class Page<T> {
  /// Makes a page of the [items] for the [request].
  const Page({required this.items, required this.request, this.next, this.prev, this.total});

  /// The items, in the sort of the [request].
  final List<T> items;

  /// The request of the page: the limit and the sort.
  final PageRequest<Enum> request;

  /// The sort values of the last item, with the tie-breaker last, or `null` on the last page.
  final List<Object?>? next;

  /// The sort values of the first item, with the tie-breaker last, or `null` on the first page.
  final List<Object?>? prev;

  /// The number of items in all pages, or `null` if the request did not ask for it.
  final int? total;

  /// Returns a page with the items that [convert] makes. The other values do not change.
  Page<U> map<U>(U Function(T item) convert) =>
      Page(items: [for (final item in items) convert(item)], request: request, next: next, prev: prev, total: total);

  @override
  String toString() => 'Page(${items.length} items, next: ${next != null}, prev: ${prev != null})';
}

/// The body of a page in a response: `{ items, page: { limit, next, prev, total } }`.
///
/// The `next` and `prev` keys are always in the body, with `null` if there is no page. The `total` key is in the
/// body only if [total] is not `null`.
final class OutgoingPage<T> {
  /// Makes the body of a page.
  const OutgoingPage({required this.items, required this.limit, this.next, this.prev, this.total});

  /// The items of the page.
  final List<T> items;

  /// The limit that the request used.
  final int limit;

  /// The cursor of the next page, or `null` on the last page.
  final String? next;

  /// The cursor of the previous page, or `null` on the first page.
  final String? prev;

  /// The number of items in all pages, or `null`.
  final int? total;

  /// Returns the contract of a page of the [item] contract. Its name is the name of [item] with `Page`, for example
  /// `OutgoingProductPage`.
  static Contract<OutgoingPage<T>> of<T>(Contract<T> item) => Contract(
    name: '${item.name}Page',
    schema: ObjectRule((r) {
      final items = r.required('items', Many(item.schema));
      final page = r.required('page', const ObjectRule(_readPage));
      return r.build(() {
        final (limit, next, prev, total) = page();
        return OutgoingPage(items: items(), limit: limit, next: next, prev: prev, total: total);
      });
    }),
    toData: (page) => {
      'items': [for (final value in page.items) item.toData(value)],
      'page': {'limit': page.limit, 'next': page.next, 'prev': page.prev, 'total': ?page.total},
    },
  );

  static Checked<(int, String?, String?, int?)> _readPage(ObjectReader r) {
    final limit = r.required('limit', const Integer(min: 1));
    final next = r.nullable('next', const TextRule());
    final prev = r.nullable('prev', const TextRule());
    final total = r.optional('total', const Integer(min: 0));
    return r.build(() => (limit(), next(), prev(), total()));
  }

  @override
  String toString() => 'OutgoingPage(${items.length} items, next: ${next != null}, prev: ${prev != null})';
}
