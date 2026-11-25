import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

enum ProductSort { createdAt, name, price }

enum Status { draft, published }

typedef ProductFilter = ({Filter<Status>? status, Filter<int>? price, Filter<String>? tag, Filter<String>? name});

final productFilter = FilterSet<ProductFilter>('ProductFilter', (f) {
  final status = f.field('status', const Choice(Status.values), ops: {.eq, .in_});
  final price = f.field('price', const Integer(min: 0), ops: {.gte, .lte});
  final tag = f.field('tag', const TextRule(maxLength: 8), ops: {.in_, .exists});
  final name = f.field('name', const TextRule(minLength: 2), ops: {.prefix});
  return f.build(() => (status: status.value, price: price.value, tag: tag.value, name: name.value));
});

const paging = Paging<ProductSort>.cursor(
  sorts: ProductSort.values,
  defaultSort: '-createdAt',
  tieBreaker: 'id',
  limit: 20,
  maxLimit: 100,
);

typedef ListProducts = ({PageRequest<ProductSort> page, ProductFilter filter});

final listProducts = RequestContract<ListProducts>(
  name: 'IncomingListProducts',
  read: (r) {
    r.rejectUnknownQuery();
    final page = r.page(paging);
    final filter = r.filters(productFilter);
    return r.build(() => (page: page.value, filter: filter.value));
  },
);

/// A verifier that accepts each cursor and keeps the query that it got. The cursor `bad` is `CursorExpired`.
final class FakeVerifier implements CursorVerifier {
  final List<String> queries = [];

  @override
  Checked<Cursor> verify(String text, {required String query}) {
    queries.add(query);
    if (text == 'bad') return Fail(Issues.single(const CursorExpired()));
    return Pass(Cursor(direction: .forward, keys: const ['k'], text: text));
  }
}

final verifier = FakeVerifier();

Checked<ListProducts> parse(Map<String, List<String>> query, {CursorVerifier? cursors}) => listProducts.parse(
  RequestParts(query: query),
  policy: ContractPolicy(cursors: cursors ?? verifier),
);

/// The code, the params and the pointer of an issue of [kind] at [pointer].
(String, String, String?) at(IssueKind kind, String? pointer) => (kind.code, '${kind.params}', pointer);

/// The code, the params and the pointer of each issue of [query].
List<(String, String, String?)> issuesOf(Map<String, List<String>> query) => [
  for (final issue in parse(query).issuesOrNull!) at(issue.kind, issue.pointer),
];

void main() {
  group('the page', () {
    test('with no parameters has the default limit and the default sort, and no cursor', () {
      final page = parse({}).valueOrNull!.page;
      expect(page, const PageRequest(limit: 20, sort: [SortKey(ProductSort.createdAt, descending: true)]));
      expect(page.cursor, isNull);
    });

    test('reads limit, sort and cursor', () {
      final page = parse({
        'limit': ['50'],
        'sort': ['-price,name'],
        'cursor': ['abc.def'],
      }).valueOrNull!.page;
      expect(page.limit, 50);
      expect(page.sort.map((key) => key.wire), ['-price', 'name']);
      expect(page.cursor?.text, 'abc.def');
      expect(page.cursor?.keys, ['k']);
      expect('$page', 'PageRequest(limit: 50, sort: -price,name, cursor)');
    });

    test('a limit over maxLimit is TooLarge at /query/limit, and is not made smaller', () {
      expect(
        issuesOf({
          'limit': ['101'],
        }),
        [
          at(const TooLarge(Bound(measure: .value, limit: 100)), '/query/limit'),
        ],
      );
      expect(
        issuesOf({
          'limit': ['0'],
        }).single.$3,
        '/query/limit',
      );
      expect(
        issuesOf({
          'limit': ['many'],
        }).single.$1,
        'cadence.type_mismatch',
      );
    });

    test('an unknown sort key is NotOneOf, and a repeated field is DuplicateItem, at its index', () {
      expect(
        issuesOf({
          'sort': ['name,colour,-name'],
        }),
        [
          at(const NotOneOf(['createdAt', 'name', 'price']), '/query/sort/1'),
          at(const DuplicateItem(0), '/query/sort/2'),
        ],
      );
    });
  });

  group('a long query', () {
    test('many unknown sort keys stop at the cap, with the same first issues', () {
      final issues = issuesOf({
        'sort': [
          [for (var i = 0; i < 4000; i++) 'x$i'].join(','),
        ],
      });
      expect(issues, hasLength(101));
      expect(issues.take(100), [
        for (var i = 0; i < 100; i++) at(const NotOneOf(['createdAt', 'name', 'price']), '/query/sort/$i'),
      ]);
      expect(issues.last.$1, 'cadence.too_many_issues');
    });

    test('many bad items of in stop at the cap, before the issues of the next filters', () {
      final issues = issuesOf({
        'filter[tag][in]': [
          [for (var i = 0; i < 4000; i++) 'much-too-long-$i'].join(','),
        ],
        'filter[name][prefix]': ['x'],
        'filter[stauts]': ['x'],
      });
      expect(issues, hasLength(101));
      expect(
        [for (final issue in issues.take(100)) issue.$3],
        [
          for (var i = 0; i < 100; i++) '/query/filter/tag/in/$i',
        ],
      );
      expect(issues.last.$1, 'cadence.too_many_issues');
    });

    test('a few bad items of in keep each issue, in the sequence of the fields of the set', () {
      expect(
        [
          for (final issue in issuesOf({
            'filter[tag][in]': ['much-too-long,ok,much-too-long'],
            'filter[price][like]': ['1'],
          }))
            issue.$3,
        ],
        ['/query/filter/price/like', '/query/filter/tag/in/0', '/query/filter/tag/in/2'],
      );
    });
  });

  group('the cursor', () {
    test('the verifier gets the normal form of the sort and the filters, in the sequence of the names', () {
      verifier.queries.clear();
      parse({
        'filter[status]': ['draft'],
        'cursor': ['c1'],
        'filter[price][gte]': ['1'],
      });
      parse({
        'cursor': ['c2'],
        'filter[price][gte]': ['1'],
        'filter[status]': ['draft'],
      });
      expect(verifier.queries, [
        'sort=-createdAt&filter[price][gte]=1&filter[status]=draft',
        'sort=-createdAt&filter[price][gte]=1&filter[status]=draft',
      ]);
    });

    test('an issue of the verifier is at /query/cursor', () {
      expect(
        issuesOf({
          'cursor': ['bad'],
        }),
        [at(const CursorExpired(), '/query/cursor')],
      );
    });

    test('with no verifier, a cursor is InvalidCursor', () {
      final issues = listProducts
          .parse(
            const RequestParts(
              query: {
                'cursor': ['c'],
              },
            ),
          )
          .issuesOrNull!;
      expect(issues.map((issue) => at(issue.kind, issue.pointer)), [at(const InvalidCursor(), '/query/cursor')]);
      expect(issues.status, 422);
    });
  });

  group('the filters', () {
    test('read each operator, with eq as the shorthand', () {
      final filter = parse({
        'filter[status]': ['published'],
        'filter[price][gte]': ['10'],
        'filter[price][lte]': ['50'],
        'filter[tag][in]': ['sale, new'],
        'filter[name][prefix]': ['La'],
      }).valueOrNull!.filter;
      expect('${filter.status}', 'Filter(eq Status.published)');
      expect(filter.status!.conditions.single.value, Status.published);
      expect(filter.price!.conditions.map((condition) => (condition.op, condition.value)), [
        (FilterOp.gte, 10),
        (FilterOp.lte, 50),
      ]);
      expect(filter.tag!.conditions.single.values, ['sale', 'new']);
      expect(filter.name!.conditions.single.value, 'La');
    });

    test('exists reads a flag', () {
      final tag = parse({
        'filter[tag][exists]': ['false'],
      }).valueOrNull!.filter.tag!;
      expect((tag.conditions.single.op, tag.conditions.single.exists), (FilterOp.exists, false));
    });

    test('a filter that is not there is null', () {
      final filter = parse({}).valueOrNull!.filter;
      expect([filter.status, filter.price, filter.tag, filter.name], everyElement(isNull));
    });

    test('a bad value reports at /query/filter/field/op, and an item of in at its index', () {
      expect(
        issuesOf({
          'filter[price][gte]': ['ten'],
        }).single.$3,
        '/query/filter/price/gte',
      );
      expect(
        issuesOf({
          'filter[tag][in]': ['sale,much-too-long'],
        }).single.$3,
        '/query/filter/tag/in/1',
      );
      expect(
        issuesOf({
          'filter[tag][exists]': ['maybe'],
        }).single.$3,
        '/query/filter/tag/exists',
      );
    });

    test('an operator that the field does not accept is NotOneOf with the accepted operators', () {
      expect(
        issuesOf({
          'filter[price][eq]': ['10'],
        }),
        [
          at(const NotOneOf(['gte', 'lte']), '/query/filter/price/eq'),
        ],
      );
      expect(
        issuesOf({
          'filter[price]': ['10'],
        }).single.$3,
        '/query/filter/price/eq',
        reason: 'the shorthand is eq',
      );
      expect(
        issuesOf({
          'filter[price][like]': ['1'],
        }).single,
        at(const NotOneOf(['gte', 'lte']), '/query/filter/price/like'),
      );
    });

    test('an unknown filter is UnknownField with DidYouMean, and a bad key is UnknownField', () {
      final issues = parse({
        'filter[stauts]': ['x'],
        'filter[a': ['1'],
      }).issuesOrNull!;
      expect(issues.map((issue) => at(issue.kind, issue.pointer)), [
        at(const UnknownField('filter[a'), '/query/filter[a'),
        at(const UnknownField('stauts'), '/query/filter/stauts'),
      ]);
      expect('${issues.last.hint}', '${const DidYouMean('status')}');
    });

    test('rejectUnknownQuery accepts the page and filter parameters, and refuses other parameters', () {
      expect(
        parse({
          'limit': ['5'],
          'sort': ['name'],
          'cursor': ['c'],
          'filter[status]': ['draft'],
        }),
        isA<Pass<ListProducts>>(),
      );
      expect(
        issuesOf({
          'offset': ['5'],
        }),
        [at(const UnknownField('offset'), '/query/offset')],
      );
    });

    test('the issues of the page and of the filters come back together', () {
      expect(
        issuesOf({
          'limit': ['500'],
          'filter[price][gte]': ['-1'],
        }).map((issue) => issue.$3),
        ['/query/limit', '/query/filter/price/gte'],
      );
    });
  });

  test('the description has the paging rules and the filters with their operators', () {
    final queries = listProducts.describe().children['query']!.children;
    expect(queries['limit']!.constraints, containsPair('maximum', 100));
    expect(queries['limit']!.constraints, containsPair('default', 20));
    expect(queries['sort']!.constraints, {
      'sorts': ['createdAt', 'name', 'price'],
      'default': '-createdAt',
      'tieBreaker': 'id',
    });
    final filters = queries['filter']!;
    expect((filters.type, filters.name), ('filters', 'ProductFilter'));
    expect(filters.children['price']!.constraints['ops'], ['gte', 'lte']);
    expect(filters.children['status']!.constraints['ops'], ['eq', 'in']);
  });

  test('FilterOp.byWire reads the name in the query', () {
    expect((FilterOp.byWire('in'), FilterOp.byWire('in_')), (FilterOp.in_, null));
  });
}
