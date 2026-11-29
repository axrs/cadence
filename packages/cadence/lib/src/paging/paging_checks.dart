/// The startup checks of the list endpoints that have cursor paging.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../app/startup_issues.dart';
import 'cursors.dart';

/// The paging that the incoming contract of an endpoint declares with `RequestReader.page`.
final class PagingDeclaration {
  /// Makes the declaration.
  const PagingDeclaration({required this.sorts, required this.defaultSort, required this.tieBreaker});

  /// The names of the fields that a client can sort by.
  final List<String> sorts;

  /// The sort if the query has no `sort`, as the text of a query.
  final String defaultSort;

  /// The unique field of the item that the engine adds at the end of each sort.
  final String tieBreaker;
}

/// The paging of an endpoint.
extension EndpointPaging on Endpoint<Object?> {
  /// The paging that the incoming contract declares, or `null` if the endpoint has no cursor paging.
  PagingDeclaration? get paging {
    final sort = incoming.describe().children['query']?.children['sort']?.constraints;
    if (sort case {
      'sorts': final List<Object?> sorts,
      'default': final String defaultSort,
      'tieBreaker': final String tieBreaker,
    }) {
      return PagingDeclaration(
        sorts: [for (final name in sorts) '${name ?? 'null'}'],
        defaultSort: defaultSort,
        tieBreaker: tieBreaker,
      );
    }
    return null;
  }

  /// Whether the `200` response is a page of `ResponseSpec.page`.
  bool get respondsWithPage => _pageItem(responses[200]?.contract) != null;
}

/// The description of the item of a page contract, or `null` if [contract] is not a page.
SchemaDescription? _pageItem(Contract<Object?>? contract) {
  if (contract == null) return null;
  final children = contract.describe().children;
  if (!children.containsKey('page')) return null;
  return children['items']?.children['item'];
}

/// Gives an issue for each problem of the paging of [endpoint].
///
/// The checks are:
///
/// 1. If the endpoint has paging, the app must have a key to sign the cursors.
/// 2. An endpoint with paging must give `ResponseSpec.page` for `200`, and a page response needs paging.
/// 3. Each key of the default sort must be a sort of the endpoint.
/// 4. If the item is an object, each sort and the tie-breaker must be a field of the item. The cursor shows the
///    sort values, so a client must see them in the items.
List<Issue> checkPaging(Endpoint<Object?> endpoint, PagingPolicy policy) => collectStartupIssues((startup) {
  void add(IssueKind kind, String reason) => startup.route(endpoint.name, kind, reason);
  final paging = endpoint.paging;
  final item = _pageItem(endpoint.responses[200]?.contract);
  if (paging == null) {
    if (item != null) {
      add(
        const Inconsistent(['incoming.page', 'responses'], 'page_without_paging'),
        'the response 200 is a page, but the incoming contract does not read the page. Call RequestReader.page.',
      );
    }
    return;
  }
  _checkPagedRoute(policy, item: item, add: add);
  _checkDefaultSort(paging, add);
  if (item != null && item.type == 'object') _checkItemFields(paging, item, add);
});

/// A function that adds a startup issue of the [kind], with the [reason].
typedef _AddIssue = void Function(IssueKind kind, String reason);

/// Adds an issue if the app has no key to sign cursors, or if the response 200 has no page [item].
void _checkPagedRoute(PagingPolicy policy, {required SchemaDescription? item, required _AddIssue add}) {
  if (policy.keys.isEmpty) {
    add(
      const Required(),
      'the route has cursor paging, so the engine signs cursors, but the app has no key. Give App.build a '
      'PagingPolicy with keys.',
    );
  }
  if (item == null) {
    add(
      const Inconsistent(['incoming.page', 'responses'], 'paging_without_page'),
      'the incoming contract reads a page, but the response 200 is not ResponseSpec.page.',
    );
  }
}

/// Adds an issue for each key of the default sort of [paging] that is not a sort of the route.
void _checkDefaultSort(PagingDeclaration paging, _AddIssue add) {
  for (final field in paging.defaultSort.split(',').map((key) => key.startsWith('-') ? key.substring(1) : key)) {
    if (!paging.sorts.contains(field)) {
      add(NotOneOf(paging.sorts), 'the default sort has "$field", which is not a sort of the route.');
    }
  }
}

/// Adds an issue for each sort of [paging], and for its tie-breaker, that is not a field of the [item]. A cursor
/// shows the sort values, so the items must show them too.
void _checkItemFields(PagingDeclaration paging, SchemaDescription item, _AddIssue add) {
  final fields = item.children.keys.toList();
  for (final field in {...paging.sorts, paging.tieBreaker}) {
    if (!fields.contains(field)) {
      add(
        NotOneOf(fields),
        'the sort "$field" is not a field of the item. A cursor shows the sort values, so the '
        'items must show them too.',
      );
    }
  }
}
