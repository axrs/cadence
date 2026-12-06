import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';
import 'support/test_issue.dart';

enum ProductInclude { images, availability }

abstract final class ProductRules {
  static const id = TextRule(pattern: r'^prd_', patternName: 'product_id');
}

Set<ProductInclude> toSet(List<ProductInclude> list) => list.toSet();

/// The `IncomingGetProduct`, with `const` rules.
final class IncomingGetProduct {
  const IncomingGetProduct({required this.productId, required this.include});
  final String productId;
  final Set<ProductInclude> include;

  static const includes = Mapped(Many(Choice(ProductInclude.values), csv: true, unique: true), toSet);

  static const contract = RequestContract<IncomingGetProduct>(
    name: 'IncomingGetProduct',
    read: _read,
    toRequest: _toRequest,
  );

  static Checked<IncomingGetProduct> _read(RequestReader r) {
    final productId = r.path('productId', ProductRules.id);
    final include = r.queryOr('include', includes, const <ProductInclude>{});
    return r.build(() => IncomingGetProduct(productId: productId.value, include: include.value));
  }

  static ClientRequestParts _toRequest(IncomingGetProduct v) => ClientRequestParts(
    path: {'productId': v.productId},
    query: {if (v.include.isNotEmpty) 'include': v.include.map((e) => e.name).join(',')},
  );
}

/// The description of the contract of GetProduct.
const getProductDescription = <String, Object?>{
  'name': 'IncomingGetProduct',
  'type': 'request',
  'constraints': {'body': 'none'},
  'children': {
    'path': {
      'type': 'object',
      'constraints': {
        'required': ['productId'],
      },
      'children': {
        'productId': {
          'type': 'string',
          'constraints': {'pattern': '^prd_', 'patternName': 'product_id'},
        },
      },
    },
    'query': {
      'type': 'object',
      'children': {
        'include': {
          'type': 'list',
          'constraints': {'csv': true, 'unique': true},
          'children': {
            'item': {
              'type': 'string',
              'constraints': {
                'enum': ['images', 'availability'],
              },
            },
          },
        },
      },
    },
  },
};

/// The description of the query of [noteContract].
const noteQueryDescription = <String, Object?>{
  'type': 'object',
  'constraints': {'strict': true},
  'children': {
    'q': {'type': 'string'},
    'limit': {
      'type': 'integer',
      'constraints': {'default': 20},
    },
  },
};

/// A contract with each kind of read. The builder calls [onBuild].
RequestContract<void> noteContract(void Function() onBuild) => RequestContract<void>(
  name: 'IncomingNote',
  body: .required,
  strictQuery: true,
  read: (r) {
    r
      ..query('q', const TextRule())
      ..queryOr('limit', const Integer(), 20)
      ..header('X-Trace', const TextRule())
      ..cookie('session', const TextRule())
      ..body(const TextRule());
    return r.build(onBuild);
  },
);

/// A contract that reads three integers from the query: `q0`, `q1` and `q2`.
final threeIntegers = RequestContract<Object?>(
  name: 'Many',
  read: (r) {
    r
      ..query('q0', const Integer())
      ..query('q1', const Integer())
      ..query('q2', const Integer());
    return r.build(() => null);
  },
);

void main() {
  group('GetProduct', () {
    test('reads the path and the query', () {
      final value = IncomingGetProduct.contract
          .parse(
            const RequestParts(
              path: {'productId': 'prd_1'},
              query: {
                'include': ['images,availability'],
              },
            ),
          )
          .valueOrNull!;
      expect(value.productId, 'prd_1');
      expect(value.include, {ProductInclude.images, ProductInclude.availability});
    });

    test('a missing query parameter gives the fallback', () {
      final value = IncomingGetProduct.contract.parse(const RequestParts(path: {'productId': 'prd_1'})).valueOrNull!;
      expect(value.include, isEmpty);
    });

    test('every problem comes back in one 422', () {
      final result = IncomingGetProduct.contract.parse(
        const RequestParts(
          path: {'productId': 'nope'},
          query: {
            'include': ['images,bogus'],
          },
        ),
      );
      expect(found(result), [
        ('/path/productId', 'cadence.invalid_format'),
        ('/query/include/1', 'cadence.not_one_of'),
      ]);
      expect(result.issuesOrNull!.status, 422);
      expect(result.issuesOrNull!.map((issue) => issue.source), [IssueSource.path, IssueSource.query]);
    });

    test('the parts of a client can have the Data of a body', () {
      const parts = ClientRequestParts(body: {'name': 'Lamp'});
      expect([parts.path, parts.query, parts.headers], everyElement(isEmpty));
      expect(parts.body, {'name': 'Lamp'});
    });

    test('toRequest gives the parts that the contract reads again', () {
      const value = IncomingGetProduct(productId: 'prd_1', include: {.images});
      final parts = IncomingGetProduct.contract.toRequest!(value);
      expect(parts.path, {'productId': 'prd_1'});
      expect(parts.query, {'include': 'images'});
      expect(parts.body, isNull);
      final again = IncomingGetProduct.contract
          .parse(
            RequestParts(
              path: parts.path,
              query: {
                'include': [parts.query['include']! as String],
              },
            ),
          )
          .valueOrNull!;
      expect(again.productId, value.productId);
      expect(again.include, value.include);
    });
  });

  group('RequestReader', () {
    Checked<Object?> readWith(RequestBuilder<Object?> read, RequestParts parts, {bool strictQuery = false}) =>
        RequestContract<Object?>(name: 'Test', read: read, strictQuery: strictQuery).parse(parts);

    test('a missing path parameter is Required at its pointer', () {
      final result = readWith((r) {
        final id = r.path('id', const TextRule());
        return r.build(() => id.value);
      }, const RequestParts());
      expect(found(result), [('/path/id', 'cadence.required')]);
    });

    test('build gives the value of each read that passed', () {
      final result = readWith(
        (r) {
          final id = r.path('id', const TextRule());
          final page = r.queryOr('page', const Integer(min: 1), 1);
          return r.build(() => (id.value, page.value));
        },
        const RequestParts(
          path: {'id': 'nte_1'},
          query: {
            'page': ['2'],
          },
        ),
      );
      expect(result.valueOrNull, ('nte_1', 2));
    });

    test('a query parameter reads its text with fromText, and a repeated parameter is a list', () {
      final result = readWith(
        (r) {
          final page = r.query('page', const Integer(min: 1));
          final tags = r.query('tag', const Many(TextRule()));
          final one = r.query('one', const Many(TextRule()));
          final missing = r.query('missing', const Integer());
          return r.build(() => (page.value, tags.value, one.value, missing.value));
        },
        const RequestParts(
          query: {
            'page': ['2'],
            'tag': ['a', 'b'],
            'one': ['x'],
          },
        ),
      );
      final (page, tags, one, missing) = result.valueOrNull! as (int?, List<String>?, List<String>?, int?);
      expect((page, missing), (2, null));
      expect(tags, ['a', 'b']);
      expect(one, ['x']);
    });

    test('a scalar query parameter that occurs two times is a TypeMismatch', () {
      final result = readWith(
        (r) {
          final page = r.query('page', const Integer());
          return r.build(() => page.value);
        },
        const RequestParts(
          query: {
            'page': ['1', '2'],
          },
        ),
      );
      expect(found(result), [('/query/page', 'cadence.type_mismatch')]);
    });

    test('a header name is not case-sensitive, and its issues are at /header', () {
      final result = readWith(
        (r) {
          final version = r.header('X-Api-Version', const Integer(min: 2));
          final missing = r.header('x-missing', const TextRule());
          return r.build(() => (version.value, missing.value));
        },
        const RequestParts(
          headers: {
            'x-api-version': ['1'],
          },
        ),
      );
      expect(found(result), [('/header/x-api-version', 'cadence.too_small')]);
    });

    test('a cookie reads its text, and a missing cookie is null', () {
      final result = readWith((r) {
        final session = r.cookie('session', const TextRule(minLength: 4));
        final other = r.cookie('other', const TextRule());
        return r.build(() => (session.value, other.value));
      }, const RequestParts(cookies: {'session': 'abcd'}));
      expect(result.valueOrNull, ('abcd', null));
      final bad = readWith((r) {
        final session = r.cookie('session', const TextRule(minLength: 4));
        return r.build(() => session.value);
      }, const RequestParts(cookies: {'session': 'ab'}));
      expect(found(bad), [('/cookie/session', 'cadence.too_small')]);
    });

    test('a strict query makes each unread parameter an UnknownField, with a hint', () {
      final result = readWith(
        (r) {
          final page = r.query('page', const Integer());
          return r.build(() => page.value);
        },
        const RequestParts(
          query: {
            'page': ['1'],
            'pag': ['2'],
            'zzz': ['3'],
          },
        ),
        strictQuery: true,
      );
      expect(found(result), [('/query/pag', 'cadence.unknown_field'), ('/query/zzz', 'cadence.unknown_field')]);
      expect((result.issuesOrNull!.first.hint! as DidYouMean).candidate, 'page');
      expect(result.issuesOrNull!.last.hint, isNull);
    });

    test('without a strict query, an unread parameter is not an issue', () {
      final result = readWith(
        (r) => r.build(() => 1),
        const RequestParts(
          query: {
            'x': ['1'],
          },
        ),
      );
      expect(result.valueOrNull, 1);
    });

    test('the issues are capped by maxIssues of the policy', () {
      const parts = RequestParts(
        query: {
          'q0': ['x'],
          'q1': ['x'],
          'q2': ['x'],
        },
      );

      final result = threeIntegers.parse(parts, policy: const ContractPolicy(maxIssues: 2));

      expect(result.issuesOrNull!.map((issue) => issue.code), [
        'cadence.type_mismatch',
        'cadence.type_mismatch',
        'cadence.too_many_issues',
      ]);
    });

    test('build does not call the builder if a read failed', () {
      final result = readWith((r) {
        final id = r.path('id', const TextRule());
        return r.build(() => id.value);
      }, const RequestParts());
      expect(result.issuesOrNull!.single.code, 'cadence.required');
    });

    test('a read function that throws gives Unexpected, and parse does not throw', () {
      final thrown = readWith((r) {
        // The value of a field that did not pass throws.
        return Pass(r.path('id', const TextRule()).value);
      }, const RequestParts());
      expect((thrown.issuesOrNull!.single.kind as Unexpected).error, isA<StateError>());
    });
  });

  group('RequestContract.body', () {
    const name = Contract<String>(name: 'Name', schema: TextRule(minLength: 1), toData: _same);
    const contract = RequestContract.body(name, name: 'IncomingName');

    test('reads the body with the contract', () {
      expect(contract.parse(const RequestParts(body: DecodedBody('Ada'))).valueOrNull, 'Ada');
    });

    test('requires the body', () {
      expect(contract.body, BodyRule.required);
      expect(contract.parse(const RequestParts()).issuesOrNull!.map((issue) => issue.code), ['cadence.required']);
    });

    test('an issue of the contract is at /body', () {
      final issues = contract.parse(const RequestParts(body: DecodedBody(''))).issuesOrNull!;
      expect(issues.map((issue) => issue.pointer), ['/body']);
    });

    test('makes the body of a client request', () {
      expect(contract.toRequest?.call('Ada').body, 'Ada');
    });

    test('describes the body', () {
      expect(contract.describe().children.keys, ['body']);
    });
  });

  group('describe', () {
    test('describes the path and the query of GetProduct', () {
      expect(IncomingGetProduct.contract.describe().toData(), getProductDescription);
    });

    test('describes each kind of read', () {
      final children = noteContract(() {}).describe().toData()['children']! as Map<String, Object?>;
      expect(children.keys, ['query', 'headers', 'cookies', 'body']);
      expect(children['query'], noteQueryDescription);
      expect((children['headers']! as Map)['children'], {
        'x-trace': {'type': 'string'},
      });
      expect(children['body'], {'type': 'string'});
    });

    test('describes the body rule', () {
      expect(noteContract(() {}).describe().toData()['constraints'], {'body': 'required'});
    });

    test('describe does not call build', () {
      var built = false;
      noteContract(() => built = true).describe();
      expect(built, isFalse);
    });

    test('keeps the reads before a value that the read function uses before build', () {
      final contract = RequestContract<String>(
        name: 'IncomingEarly',
        read: (r) {
          final id = r.path('id', const TextRule());
          final upper = id.value.toUpperCase();
          r.query('never', const TextRule());
          return r.build(() => upper);
        },
      );
      expect((contract.describe().toData()['children']! as Map).keys, ['path']);
      expect(contract.describe(), contract.describe());
    });
  });
}

Object? _same(String value) => value;
