import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const key = 'a-key-of-thirty-two-bytes-or-more';

enum ProductSort { createdAt, name, price }

final class Product {
  const Product(this.id, this.name);

  final String id;
  final String name;

  static const contract = Contract<Product>(name: 'OutgoingProduct', schema: ObjectRule(_read), toData: _toData);

  static Checked<Product> _read(ObjectReader r) {
    final id = r.required('id', const TextRule());
    final name = r.required('name', const TextRule());
    return r.build(() => Product(id(), name()));
  }

  static Object? _toData(Product product) => {'id': product.id, 'name': product.name};
}

RequestContract<PageRequest<ProductSort>> paged({List<ProductSort> sorts = const [ProductSort.name], String? first}) =>
    RequestContract(
      name: 'IncomingListProducts',
      read: (r) {
        final page = r.page(Paging.cursor(sorts: sorts, defaultSort: first ?? sorts.first.name, tieBreaker: 'id'));
        return r.build(() => page());
      },
    );

const unpaged = RequestContract<String>(name: 'IncomingNothing', read: _nothing);

Checked<String> _nothing(RequestReader r) => r.build(() => '');

/// A handler that the checks never call.
final class NoHandler<T> extends ActionHandler<T> {
  const NoHandler();

  @override
  Future<Reply> handle(T incoming, RequestContext ctx) async => const Reply.noContent();
}

Endpoint<T> endpoint<T>(RequestContract<T> incoming, Map<int, ResponseSpec> responses) => Endpoint<T>.get(
  '/products',
  name: 'ListProducts',
  incoming: incoming,
  authentication: Authentication.none,
  responses: responses,
);

/// The code, the pointer and the hint of each issue of the build with [endpoint].
List<(String, String?, String)> issuesOf<T>(
  Endpoint<T> endpoint, {
  PagingPolicy paging = const PagingPolicy(keys: [key]),
}) {
  final built = App.build<String, String>(
    routes: [Route.of(endpoint, (_) => NoHandler<T>())],
    root: 'root',
    work: const UnitOfWork.none(reason: 'no store'),
    paging: paging,
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  );
  return [for (final issue in built.issuesOrNull ?? const <Issue>[]) (issue.code, issue.at.pointer, '${issue.hint}')];
}

final page = {200: ResponseSpec.page(Product.contract)};

void main() {
  test('a route with paging, a page response, sorts of the item and a key builds', () {
    expect(issuesOf(endpoint(paged(), page)), isEmpty);
  });

  test('the paging of an endpoint comes from its incoming contract', () {
    final declared = endpoint(paged(sorts: [ProductSort.name, ProductSort.price], first: '-price'), page).paging!;
    expect(declared.sorts, ['name', 'price']);
    expect((declared.defaultSort, declared.tieBreaker), ('-price', 'id'));
    expect(endpoint(unpaged, page).paging, isNull);
    expect(endpoint(paged(), page).respondsWithPage, isTrue);
  });

  test('a route with paging implies the cursor issues', () {
    final implied = endpoint(paged(), page).impliedIssues;
    expect(implied, containsAll([InvalidCursor.info, CursorMismatch.info, CursorExpired.info]));
    expect(endpoint(unpaged, const {204: ResponseSpec.empty()}).impliedIssues, isNot(contains(InvalidCursor.info)));
  });

  test('a sort that is not a field of the item is NotOneOf', () {
    final issues = issuesOf(endpoint(paged(sorts: [ProductSort.name, ProductSort.price]), page));
    expect(issues.map((issue) => (issue.$1, issue.$2)), [('cadence.not_one_of', '/routes/ListProducts')]);
    expect(issues.single.$3, contains('the sort "price" is not a field of the item'));
  });

  test('a default sort that is not a sort is NotOneOf', () {
    final issues = issuesOf(endpoint(paged(first: '-createdAt'), page));
    expect(issues.single.$3, contains('the default sort has "createdAt"'));
  });

  test('paging without a page response, and a page response without paging, are Inconsistent', () {
    expect(
      issuesOf(endpoint(paged(), const {204: ResponseSpec.empty()})).single.$3,
      contains('is not ResponseSpec.page'),
    );
    expect(issuesOf(endpoint(unpaged, page)).single.$3, contains('does not read the page'));
  });

  test('all the problems come back together', () {
    final issues = issuesOf(
      endpoint(paged(sorts: [ProductSort.price], first: 'createdAt'), page),
      paging: const PagingPolicy.none(),
    );
    expect(issues.map((issue) => issue.$1), ['cadence.required', 'cadence.not_one_of', 'cadence.not_one_of']);
  });
}
