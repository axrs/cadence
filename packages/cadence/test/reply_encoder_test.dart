import 'dart:convert' hide JsonCodec;
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class Product {
  const Product(this.id, this.updatedAt);
  final String id;
  final DateTime updatedAt;

  static const contract = Contract<Product>(name: 'Product', schema: ObjectRule(_read), toData: _toData);

  static Checked<Product> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
    final updatedAt = f.required('updatedAt', const Timestamp());
    return f.build(() => Product(id.value, updatedAt.value));
  }

  static Object? _toData(Product p) => {'id': p.id, 'updatedAt': DataTimestamp(p.updatedAt)};
}

final product = Product('prd_1', DateTime.utc(2026, 12, 7));

final encoder = ReplyEncoder(CodecRegistry(const [JsonCodec(), FormCodec()], fallback: const JsonCodec()));
final strict = ReplyEncoder(encoder.codecs, strictAccept: true);

EncodedReply encode(Reply reply, {String? accept, ReplyEncoder? using}) =>
    (using ?? encoder).encode(reply, accept: AcceptHeader.parse(accept), requestId: 'req_1');

Object? bodyOf(EncodedReply encoded) => jsonDecode(utf8.decode(encoded.response.body.bytes!));

/// The problem of a 500 that shows only the internal issue.
const internalProblem = {
  'type': 'about:blank',
  'title': 'An internal error occurred',
  'status': 500,
  'requestId': 'req_1',
  'issues': [
    {'code': 'cadence.internal', 'source': 'internal', 'message': 'An internal error occurred'},
  ],
};

void main() {
  group('Respond', () {
    test('a Contracted payload is JSON, with Vary: Accept', () {
      final response = encode(Reply.ok(Product.contract.of(product))).response;
      expect((response.status, response.body.contentType), (200, 'application/json'));
      expect(response.headers.first('vary'), 'Accept');
    });

    test('a Contracted payload has the Data of its contract, with no issues', () {
      final encoded = encode(Reply.ok(Product.contract.of(product)));
      expect(bodyOf(encoded), {'id': 'prd_1', 'updatedAt': '2026-12-07T00:00:00.000Z'});
      expect(encoded.issues, isNull);
      expect(encoded.negotiation!.matched, isTrue);
    });

    test('the headers of the reply stay, but they do not change Content-Type', () {
      final headers = const Headers.empty().add('etag', '"1"').add('content-type', 'text/plain');
      final response = encode(Reply.ok(Product.contract.of(product), headers: headers)).response;
      expect(response.headers.first('etag'), '"1"');
      expect(response.headers.contains('content-type'), isFalse);
      expect(response.body.contentType, 'application/json');
    });

    test('created keeps the status and the location', () {
      final location = Uri.parse('/products/prd_1');
      final response = encode(Reply.created(Product.contract.of(product), location: location)).response;
      expect((response.status, response.headers.first('location')), (201, '/products/prd_1'));
    });

    test('an empty payload has no body and no negotiation', () {
      final encoded = encode(const Reply.noContent(), accept: 'text/html');
      expect(encoded.response.status, 204);
      expect(encoded.response.body.length, 0);
      expect(encoded.response.headers.contains('vary'), isFalse);
      expect(encoded.negotiation, isNull);
    });

    test('a raw payload keeps its bytes and its content type, with no negotiation', () {
      const body = EncodedBody.bytes([1, 2, 3], contentType: 'image/png');
      final encoded = encode(const Reply.ok(RawPayload(body)), accept: 'application/json');
      expect(encoded.response.body, same(body));
      expect(encoded.negotiation, isNull);
    });

    test('an Accept that no codec agrees with uses the fallback codec', () {
      final encoded = encode(Reply.ok(Product.contract.of(product)), accept: 'text/html');
      expect(encoded.response.status, 200);
      expect(encoded.response.body.contentType, 'application/json');
      expect(encoded.negotiation!.matched, isFalse);
    });

    test('with strictAccept, the same Accept is a 406 problem with the fallback codec', () {
      final encoded = encode(Reply.ok(Product.contract.of(product)), accept: 'text/html', using: strict);
      expect(encoded.response.status, 406);
      expect(encoded.response.body.contentType, 'application/problem+json');
      expect(bodyOf(encoded), containsPair('status', 406));
      expect(encoded.issues!.single.code, 'cadence.not_acceptable');
    });

    group('a value that its contract refuses', () {
      final encoded = encode(Reply.ok(Product.contract.of(Product('bad', DateTime.utc(2026)))));

      test('is a 500 with one internal issue', () {
        expect(encoded.response.status, 500);
        expect(bodyOf(encoded), internalProblem);
      });

      test('gives the full issues for the logs', () {
        final issue = encoded.issues!.single;
        expect((issue.code, issue.causes!.single.at.pointer), ('cadence.contract_violation', '/id'));
        expect(encoded.logged, isNull);
      });
    });

    group('with OutgoingPolicy.logAndSend', () {
      final lenient = ReplyEncoder(encoder.codecs, outgoing: .logAndSend);

      group('a value that its contract refuses', () {
        final encoded = encode(Reply.ok(Product.contract.of(Product('bad', DateTime.utc(2026)))), using: lenient);

        test('is sent', () {
          expect(encoded.response.status, 200);
          expect(bodyOf(encoded), {'id': 'bad', 'updatedAt': '2026-01-01T00:00:00.000Z'});
          expect(encoded.issues, isNull);
        });

        test('gives the violation in logged', () {
          final logged = encoded.logged!.single;
          expect((logged.code, logged.causes!.single.at.pointer), ('cadence.contract_violation', '/id'));
        });
      });

      test('a value that agrees with its contract has nothing in logged', () {
        expect(encode(Reply.ok(Product.contract.of(product)), using: lenient).logged, isNull);
      });

      test('a toData that throws is still a 500, because there is no Data to send', () {
        const broken = Contract<Product>(name: 'Product', schema: ObjectRule(Product._read), toData: _throws);
        final encoded = encode(Reply.ok(broken.of(product)), using: lenient);
        expect(encoded.response.status, 500);
        expect((encoded.issues!.single.code, encoded.logged), ('cadence.unexpected', null));
      });
    });
  });

  group('Reject', () {
    group('a NotFound', () {
      final encoded = encode(Reply.fail(const NotFound('product', id: 'prd_9')));

      test('is a problem with the status of the issues', () {
        expect(encoded.response.status, 404);
        final body = bodyOf(encoded)! as Map<String, Object?>;
        expect((body['status'], body['requestId']), (404, 'req_1'));
        expect((body['issues']! as List).single, containsPair('code', 'cadence.not_found'));
      });

      test('is a problem in a fixed media type, with Vary: Accept', () {
        expect(encoded.response.body.contentType, 'application/problem+json');
        expect(encoded.response.body.fixesMediaType, isTrue);
        expect(encoded.response.headers.first('vary'), 'Accept');
      });
    });

    test('a status from the handler replaces the status of the issues', () {
      final encoded = encode(Reply.reject(Issues.single(const NotFound('product')), status: 410));
      expect(encoded.response.status, 410);
      expect(bodyOf(encoded), containsPair('status', 410));
    });

    test('a problem does not give 406, also with strictAccept', () {
      final encoded = encode(Reply.fail(const NotFound('product')), accept: 'text/html', using: strict);
      expect(encoded.response.status, 404);
      expect(encoded.response.body.contentType, 'application/problem+json');
    });
  });

  test('if the messages throw, the problem uses the English messages, and encode does not throw', () {
    final broken = ReplyEncoder(encoder.codecs, messages: const _Throwing());
    final encoded = broken.encode(Reply.fail(const NotFound('product')));
    expect(encoded.response.status, 404);
    final problem = jsonDecode(utf8.decode(encoded.response.body.bytes!)) as Map<String, Object?>;
    expect(problem['title'], const EnglishIssueMessages().title(404));
  });

  test('a ProblemCodec writes a problem with encodeProblem, and a body with encode', () {
    final tagged = ReplyEncoder(CodecRegistry(const [_TaggedCodec()], fallback: const _TaggedCodec()));
    String text(EncodedReply encoded) => utf8.decode(encoded.response.body.bytes!);
    final problem = tagged.encode(Reply.fail(const NotFound('product')));
    expect((problem.response.status, problem.response.body.contentType), (404, 'text/problem+tagged'));
    expect(text(problem), startsWith('problem:'));
    expect(text(tagged.encode(Reply.ok(Product.contract.of(product)))), startsWith('body:'));
  });
}

/// A codec that writes `problem:` or `body:` before the JSON text.
final class _TaggedCodec implements ProblemCodec {
  const _TaggedCodec();

  @override
  MediaType get mediaType => const MediaType('text', 'tagged');

  @override
  Set<MediaType> get accepts => {mediaType};

  @override
  MediaType get problemType => const MediaType('text', 'problem+tagged');

  @override
  bool get canDecode => false;

  @override
  bool get canEncode => true;

  @override
  bool get textOnly => false;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) =>
      Fail(Issues.single(const Malformed('tagged')));

  @override
  Checked<EncodedBody> encode(Object? data) => _write('body', data);

  @override
  Checked<EncodedBody> encodeProblem(Object? data) => _write('problem', data);

  Checked<EncodedBody> _write(String tag, Object? data) => const JsonCodec()
      .encode(data)
      .map((body) => EncodedBody.bytes([...utf8.encode('$tag:'), ...?body.bytes], contentType: '$mediaType'));
}

final class _Throwing extends EnglishIssueMessages {
  const _Throwing();

  @override
  String title(int status) => throw StateError('no title');
}

Object? _throws(Product product) => throw StateError('broken toData');
