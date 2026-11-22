/// The columns of the product list, and the product list in memory.
///
/// `InMemoryProductStore` and `PgProductStore` use the same columns. Thus a cursor gives the same next page on each
/// database.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:shop_contracts/shop_contracts.dart';

import 'product.dart';

/// The column of each sort of the list. The memory store and the Postgres store use the same values.
final listColumns = <ListSort, PgSortColumn<Product>>{
  ListSort.name: PgSortColumn('name', (p) => p.name),
  ListSort.updatedAt: PgSortColumn('updated_at', (p) => p.updatedAt, param: (key) => DateTime.parse('${key ?? ''}')),
};

/// The tie-breaker of the list: the id of the product.
final listTieBreaker = PgSortColumn<Product>('product_id', (p) => p.id.value);

/// The column of each filter of the list.
const listFilterColumns = {'currency': PgFilterColumn('currency'), 'name': PgFilterColumn('name')};

/// The filters of [filter], by the name of the field.
Map<String, Filter<Object?>?> listFilters(ProductFilter filter) => {'currency': filter.currency, 'name': filter.name};

/// Gives the page of the published [products] that agree with [filter], with the rules of a keyset store.
///
/// The function sorts the products and keeps the products after the cursor, the same as the `WHERE` and the
/// `ORDER BY` of `PgKeyset`. This function does not throw.
Checked<Page<Product>> listInMemory(List<Product> products, PageRequest<ListSort> request, ProductFilter filter) =>
    PgKeyset.of(request, columns: listColumns, tieBreaker: listTieBreaker).map((keyset) {
      final columns = [for (final key in request.sort) listColumns[key.field]!, listTieBreaker];
      final backward = request.cursor?.direction == .backward;
      final last = request.sort.lastOrNull?.descending ?? false;
      final descending = [for (final key in request.sort) key.descending != backward, last != backward];
      List<Object?> keys(Product p) => [for (final column in columns) column.value(p)];
      int compare(List<Object?> a, List<Object?> b) {
        for (var i = 0; i < a.length; i++) {
          final order = (a[i]! as Comparable<Object>).compareTo(b[i]!);
          if (order != 0) return descending[i] ? -order : order;
        }
        return 0;
      }

      final after = switch (request.cursor) {
        final cursor? => [
          for (final (index, column) in columns.indexed) (column.param ?? (key) => key)(cursor.keys[index]),
        ],
        null => null,
      };
      final rows = [
        for (final p in products)
          if (p.status == .published && _matches(p, filter) && (after == null || compare(keys(p), after) > 0)) p,
      ]..sort((a, b) => compare(keys(a), keys(b)));
      return keyset.page(rows.take(keyset.fetch).toList());
    });

/// Whether the product [p] agrees with each condition of the [filter].
bool _matches(Product p, ProductFilter filter) {
  for (final condition in filter.currency?.conditions ?? const <Condition<String>>[]) {
    if (!condition.values.contains(p.price.currency)) return false;
  }
  for (final condition in filter.name?.conditions ?? const <Condition<String>>[]) {
    if (!p.name.startsWith(condition.value)) return false;
  }
  return true;
}
