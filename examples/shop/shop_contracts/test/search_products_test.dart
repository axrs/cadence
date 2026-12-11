/// Tests the query parameters of `SearchProducts` with no server.
///
/// The tests show the defaults, the change of each text into its type, and one result with each bad parameter.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';

/// Parses a `SearchProducts` request with the query string [query].
Checked<IncomingSearchProducts> parse(Map<String, List<String>> query) =>
    IncomingSearchProducts.contract.parse(RequestParts(query: query));

/// The codes and the pointers of the issues of [result].
List<(String, String?)> issuesOf(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!) (issue.code, issue.pointer),
];

void main() {
  test('no parameters give the defaults', () {
    final search = parse(const {}).valueOrNull!;
    expect((search.text, search.currency, search.sort, search.limit), (null, null, ProductSort.name, 20));
    expect(search.include, isEmpty);
  });

  test('each parameter changes from a text into its type', () {
    final search = parse(const {
      'q': ['  lamp '],
      'minPrice': ['10.00'],
      'maxPrice': ['99.99'],
      'currency': ['EUR'],
      'sort': ['-price'],
      'limit': ['5'],
      'include': ['images,availability'],
    }).valueOrNull!;
    expect((search.text, search.minPrice, search.maxPrice, search.currency), ('lamp', '10.00', '99.99', 'EUR'));
    expect((search.sort, search.limit), (ProductSort.priceDown, 5));
    expect(search.include, {ProductInclude.images, ProductInclude.availability});
  });

  for (final sort in ProductSort.values) {
    test('sort uses the wire name ${sort.wire} for ${sort.name}', () {
      expect(
        parse({
          'sort': [sort.wire],
        }).valueOrNull!.sort,
        sort,
      );
    });
  }

  test('every bad parameter comes back at once, with a pointer to it', () {
    final result = parse(const {
      'q': [''],
      'minPrice': ['10'],
      'currency': ['eur'],
      'sort': ['cheapest'],
      'limit': ['500'],
      'include': ['images,images'],
      'colour': ['red'],
    });
    expect(issuesOf(result), [
      ('cadence.too_small', '/query/q'),
      ('cadence.invalid_format', '/query/minPrice'),
      ('cadence.invalid_format', '/query/currency'),
      ('cadence.not_one_of', '/query/sort'),
      ('cadence.too_large', '/query/limit'),
      ('cadence.duplicate_item', '/query/include/1'),
      ('cadence.unknown_field', '/query/colour'),
    ]);
  });

  test('a limit that is not a number is an issue of its type', () {
    expect(
      issuesOf(
        parse(const {
          'limit': ['ten'],
        }),
      ),
      [('cadence.type_mismatch', '/query/limit')],
    );
  });

  group('toRequest', () {
    const search = IncomingSearchProducts(
      text: 'lamp',
      currency: 'EUR',
      maxPrice: '50.00',
      sort: .priceUp,
      limit: 3,
    );
    final query = IncomingSearchProducts.contract.toRequest!(search).query;

    test('gives only the parameters that are not defaults', () {
      expect(query, {'q': 'lamp', 'maxPrice': '50.00', 'currency': 'EUR', 'sort': 'price', 'limit': '3'});
      expect(IncomingSearchProducts.contract.toRequest!(const IncomingSearchProducts()).query, isEmpty);
    });

    test('gives parameters that parse to the same search', () {
      final parsed = parse(query.map((key, value) => MapEntry(key, ['$value']))).valueOrNull!;
      expect(
        (parsed.text, parsed.maxPrice, parsed.currency, parsed.sort, parsed.limit),
        ('lamp', '50.00', 'EUR', ProductSort.priceUp, 3),
      );
    });
  });
}
