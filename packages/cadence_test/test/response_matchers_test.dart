import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/products_app.dart';

/// The message of the failure when [item] does not match [matcher].
String mismatch(Object? item, Matcher matcher) {
  try {
    expect(item, matcher);
  } on TestFailure catch (failure) {
    return failure.message ?? '';
  }
  fail('$item matches $matcher');
}

void main() {
  late MkResponse found;
  late MkResponse missing;
  late MkResponse invalid;
  late MkResponse csv;

  setUpAll(() async {
    found = await send(MkRequest.get('/products/prd_1'));
    missing = await send(MkRequest.get('/products/prd_404'));
    invalid = await send(MkRequest.get('/products/nope?limit=99'));
    csv = await send(MkRequest.get('/products/prd_raw'));
  });

  group('hasStatus', () {
    test('matches a number or a matcher', () {
      expect(found, hasStatus(200));
      expect(missing, hasStatus(greaterThanOrEqualTo(400)));
      expect(found, isNot(hasStatus(404)));
    });

    test('the message shows the status and the issues of a problem', () {
      final message = mismatch(invalid, hasStatus(200));
      expect(message, contains('an MkResponse with status <200>'));
      expect(message, contains('has status <422>'));
      expect(message, contains('[cadence.invalid_format at /path/id, cadence.too_large at /query/limit]'));
    });

    test('the message shows the codes in the namespace of the app, as hasProblem does', () async {
      final handled = await app.handle(MkRequest.get('/products/nope?limit=99').toRaw().valueOrNull!);
      final shop = await MkResponse.read(handled, codecs: app.codecs, namespace: 'shop');
      expect(
        mismatch(shop, hasStatus(200)),
        contains('[shop.invalid_format at /path/id, shop.too_large at /query/limit]'),
      );
      expect(
        mismatch(shop, hasContract(Product.contract)),
        contains('because of the issues [shop.required at /body/id'),
      );
    });

    test('does not match a value that is not an MkResponse', () {
      expect(mismatch(200, hasStatus(200)), contains('is not an MkResponse'));
    });
  });

  group('hasData', () {
    test('compares the decoded Data, or gives it to a matcher', () {
      expect(found, hasData({'id': 'prd_1', 'name': 'Lamp'}));
      expect(found, hasData(containsPair('name', 'Lamp')));
      expect(missing, hasData(containsPair('status', 404)));
    });

    test('the message shows the Data and the difference', () {
      final message = mismatch(found, hasData({'id': 'prd_1', 'name': 'Desk'}));
      expect(message, contains("has Data {'id': 'prd_1', 'name': 'Lamp'}"));
      expect(message, contains('Desk'));
    });

    test('a body that does not decode does not match, and the message shows the issues', () {
      expect(csv, isNot(hasData(anything)));
      expect(
        mismatch(csv, hasData(anything)),
        contains('does not give Data, because of the issues [cadence.unsupported_media_type at /header]'),
      );
    });
  });

  group('hasContract', () {
    test('matches Data that parses with the contract', () {
      expect(found, hasContract(Product.contract));
      expect(found, hasContract(Product.contract, isA<Product>().having((p) => p.name, 'name', 'Lamp')));
    });

    test('a value that does not match the value matcher gives a message', () {
      final matcher = hasContract(Product.contract, isA<Product>().having((p) => p.name, 'name', 'Desk'));
      expect(mismatch(found, matcher), contains("which has `name` with value 'Lamp'"));
    });

    test('Data that does not parse does not match, and the message shows the issues', () {
      final message = mismatch(missing, hasContract(Product.contract));
      expect(message, contains('an MkResponse with a value of Product'));
      expect(
        message,
        contains('does not give a value of Product, because of the issues [cadence.required at /body/id'),
      );
    });
  });

  group('hasHeader', () {
    test('matches the values of the header, with a name that is not case-sensitive', () {
      expect(found, hasHeader('X-Request-Id', ['req_test']));
      expect(found, hasHeader('vary', [startsWith('Accept')]));
    });

    test('a header that is not there gives an empty list', () {
      expect(found, hasHeader('etag', isEmpty));
      expect(mismatch(found, hasHeader('etag', ['"v1"'])), contains('has header etag []'));
    });

    test('Content-Type comes from the body', () {
      expect(found, hasHeader('Content-Type', [startsWith('application/json')]));
      expect(missing, hasHeader('content-type', [startsWith('application/problem+json')]));
    });
  });

  test('the matchers go together with allOf', () {
    expect(found, allOf(hasStatus(200), hasContract(Product.contract), hasHeader('x-request-id', ['req_test'])));
  });
}
