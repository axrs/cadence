import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

PathTemplate template(String text) => PathTemplate.parse(text).valueOrNull!;

List<String> reasons(String text) => [
  for (final issue in PathTemplate.parse(text).issuesOrNull!) (issue.hint! as Because).reason,
];

void main() {
  group('parse', () {
    test('gives the segments and the parameters', () {
      final t = template('/shops/:shopId/orders/:orderId');
      expect(t.segments.map((s) => s.toString()), ['shops', ':shopId', 'orders', ':orderId']);
      expect(t.parameters, ['shopId', 'orderId']);
      expect(t.toString(), '/shops/:shopId/orders/:orderId');
    });

    test('the root template has no segments', () {
      expect(template('/').segments, isEmpty);
    });

    test('a template with problems gives all of them in one Fail', () {
      expect(reasons('products//:id/:id/:1x'), [
        'The template must start with "/".',
        'The template has an empty segment.',
        'The parameter name "id" occurs more than one time.',
        'The parameter name "1x" is not a Dart identifier.',
      ]);
      final issue = PathTemplate.parse('/a/').issuesOrNull!.single;
      expect(
        (issue.code, issue.source, issue.params['name']),
        (
          'cadence.invalid_format',
          IssueSource.internal,
          'path_template',
        ),
      );
      expect((issue.received as Recorded).value, '/a/');
    });

    test('a literal segment with an escape, a query or a fragment is a problem', () {
      expect(reasons('/files/my%20docs'), orderedEquals([contains('"my%20docs"')]));
      expect(reasons('/a?b/c#d'), orderedEquals([contains('"a?b"'), contains('"c#d"')]));
      expect(template('/files/my docs').match('/files/my%20docs'), <String, String>{});
    });

    test('a parameter with no name is a problem', () {
      expect(reasons('/a/:'), ['The parameter name "" is not a Dart identifier.']);
    });
  });

  group('match', () {
    final product = template('/products/:productId');
    final lines = template('/orders/:orderId/lines/:lineId');

    // Each row: the template, the path, and the parameters, or null for no match.
    final table = <(PathTemplate, String, Map<String, String>?)>[
      (product, '/products/prd_1', {'productId': 'prd_1'}),
      (product, '/products', null),
      (product, '/products/', null),
      (product, '/products/prd_1/', null),
      (product, '/products/prd_1/extra', null),
      (product, '/Products/prd_1', null),
      (product, 'products/prd_1', null),
      (lines, '/orders/o1/lines/l2', {'orderId': 'o1', 'lineId': 'l2'}),
      (lines, '/orders//lines/l2', null),
      (lines, '/orders/o1/items/l2', null),
      (template('/'), '/', <String, String>{}),
      (template('/'), '/x', null),
      (template('/products'), '/products', <String, String>{}),
      (template('/products'), '/products/', null),
    ];

    for (final (t, path, expected) in table) {
      test('$t with $path gives $expected', () => expect(t.match(path), expected));
    }

    test('a unicode path decodes, in a literal and in a parameter', () {
      expect(template('/café/:name').match('/caf%C3%A9/cr%C3%A8me%20br%C3%BBl%C3%A9e'), {'name': 'crème brûlée'});
      expect(template('/tags/:tag').match('/tags/%E6%9D%B1%E4%BA%AC'), {'tag': '東京'});
      expect(template('/tags/:tag').match('/tags/😀'), {'tag': '😀'});
    });

    test('an encoded slash is a part of the value, not a separator', () {
      expect(product.match('/products/a%2Fb'), {'productId': 'a/b'});
    });

    test('an escape that does not decode does not match, and match does not throw', () {
      expect(product.match('/products/%zz'), isNull);
      expect(product.match('/products/%FF'), isNull);
    });

    test('a template matches the path of a Uri', () {
      final uri = Uri.parse('https://shop.example/products/prd%201?include=images');
      expect(product.match(uri.path), {'productId': 'prd 1'});
    });
  });

  group('RequestPath', () {
    test('splits the path at each slash and decodes each segment one time', () {
      expect(RequestPath.tryParse('/caf%C3%A9/a%2Fb/')?.segments, ['café', 'a/b', '']);
      expect(RequestPath.tryParse('/')?.segments, isEmpty);
    });

    test('a segment with an escape that does not decode is null, and parse does not throw', () {
      expect(RequestPath.tryParse('/products/%zz/%FF')?.segments, ['products', null, null]);
    });

    test('a path that does not start with a slash gives null', () {
      expect(RequestPath.tryParse('products'), isNull);
      expect(RequestPath.tryParse(''), isNull);
    });

    for (final path in ['/orders/o%201/lines/l1', '/orders/o1/lines', '/orders/%zz/lines/l1', '/orders//lines/l1']) {
      test('matchPath gives the same result as match for $path', () {
        final line = template('/orders/:orderId/lines/:lineId');
        expect(line.matchPath(RequestPath.tryParse(path)!), line.match(path));
      });
    }
  });
}
