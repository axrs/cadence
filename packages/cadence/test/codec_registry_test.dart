import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// A codec for `application/cbor` that only has a media type. The tests do not encode or decode with it.
final class FakeCborCodec implements Codec {
  const FakeCborCodec();

  @override
  MediaType get mediaType => const MediaType('application', 'cbor');

  @override
  Set<MediaType> get accepts => {mediaType};

  @override
  MediaType get problemType => mediaType;

  @override
  bool get canDecode => true;

  @override
  bool get canEncode => true;

  @override
  bool get textOnly => false;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) =>
      const Pass(null);

  @override
  Checked<EncodedBody> encode(Object? data) => const Pass(EncodedBody.empty);
}

const json = JsonCodec();
const cbor = FakeCborCodec();
const form = FormCodec();

final registry = CodecRegistry(const [json, cbor, form], fallback: json);

String? chosen(String? accept, {bool problem = false, bool strict = false}) =>
    switch (registry.negotiate(AcceptHeader.parse(accept), problem: problem, strict: strict)) {
      Pass(:final value) => '${value.mediaType}${value.matched ? '' : ' (fallback)'}',
      Fail(:final issues) => issues.single.code,
    };

void main() {
  group('AcceptHeader', () {
    test('a missing or empty header accepts each media type', () {
      expect(AcceptHeader.parse(null).ranges.single.type.essence, '*/*');
      expect(AcceptHeader.parse('  '), same(AcceptHeader.any));
    });

    test('parse keeps the order, reads q, and ignores a range that does not parse', () {
      final accept = AcceptHeader.parse('text/html, nonsense, application/*;q=0.5, */*;q=x');
      expect(accept.ranges.map((r) => r.toString()), ['text/html', 'application/*; q=0.5', '*/*']);
      expect(accept.ranges.map((r) => r.specificity), [2, 1, 0]);
    });

    test('a q outside 0 to 1 is clamped', () {
      expect(AcceptHeader.parse('a/b;q=7, c/d;q=-1').ranges.map((r) => r.q), [1, 0]);
    });

    test('the most specific range gives the quality', () {
      final accept = AcceptHeader.parse('application/*;q=0.2, application/json;q=0.9, */*;q=0.1');
      expect(accept.qualityOf(.json), (0.9, 2));
      expect(accept.qualityOf(const MediaType('application', 'cbor')), (0.2, 1));
      expect(accept.qualityOf(const MediaType('text', 'csv')), (0.1, 0));
      expect(AcceptHeader.parse('text/html').qualityOf(.json), (0, -1));
    });
  });

  group('negotiate', () {
    // Each row: the Accept header, and the media type of the response.
    const table = <(String?, String)>[
      (null, 'application/json'),
      ('*/*', 'application/json'),
      ('application/*', 'application/json'),
      ('application/cbor', 'application/cbor'),
      ('application/json, application/cbor', 'application/json'),
      ('application/cbor, application/json', 'application/json'),
      ('application/json;q=0.5, application/cbor', 'application/cbor'),
      ('application/*;q=0.5, application/cbor;q=0.5', 'application/cbor'),
      ('application/json;q=0, */*', 'application/cbor'),
      ('application/json; charset=utf-8', 'application/json'),
      ('APPLICATION/CBOR', 'application/cbor'),
      ('text/html', 'application/json (fallback)'),
      ('application/x-www-form-urlencoded', 'application/json (fallback)'),
      ('application/json;q=0, application/cbor;q=0', 'application/json (fallback)'),
      ('', 'application/json'),
      ('application/vnd.shop.v2+json', 'application/json'),
      ('application/vnd.shop.v2+cbor', 'application/cbor'),
      ('application/vnd.shop.v2+json;q=0.2, application/vnd.shop.v2+cbor', 'application/cbor'),
      ('application/vnd.shop.v2+json;q=0', 'application/json (fallback)'),
      ('text/vnd.shop+json', 'application/json (fallback)'),
    ];

    for (final (accept, expected) in table) {
      test('Accept: $accept gives $expected', () => expect(chosen(accept), expected));
    }

    test('strict gives 406 with the header and the media types that the codecs can encode', () {
      final issue = registry.negotiate(AcceptHeader.parse('text/html'), strict: true).issuesOrNull!.single;
      expect(issue.status, 406);
      expect(issue.params, {
        'accept': 'text/html',
        'available': ['application/json', 'application/cbor'],
      });
      expect(chosen('application/json', strict: true), 'application/json');
      expect(chosen('application/vnd.shop.v2+json', strict: true), 'application/json');
      expect(chosen('application/vnd.shop.v2+xml', strict: true), 'cadence.not_acceptable');
    });

    // Each row: the Accept header, and the media type of a problem response.
    const problems = <(String?, String)>[
      (null, 'application/problem+json'),
      ('application/json', 'application/problem+json'),
      ('application/problem+json', 'application/problem+json'),
      ('application/cbor', 'application/cbor'),
      ('text/html', 'application/problem+json (fallback)'),
    ];

    for (final (accept, expected) in problems) {
      test('a problem with Accept: $accept gives $expected', () => expect(chosen(accept, problem: true), expected));
    }
  });

  group('forContentType', () {
    // Each row: the Content-Type, and the codec or the issue.
    final table = <(String?, String)>[
      ('application/json', 'json'),
      ('application/json; charset=utf-8', 'json'),
      ('Application/JSON', 'json'),
      ('application/merge-patch+json', 'json'),
      ('application/cbor', 'cbor'),
      ('application/x-www-form-urlencoded', 'form'),
      ('text/plain', 'cadence.unsupported_media_type'),
      ('application/jsonx', 'cadence.unsupported_media_type'),
      ('not a type', 'cadence.unsupported_media_type'),
      (null, 'cadence.unsupported_media_type'),
    ];

    String result(String? contentType) => switch (registry.forContentType(contentType)) {
      Pass(value: JsonCodec()) => 'json',
      Pass(value: FakeCborCodec()) => 'cbor',
      Pass(value: FormCodec()) => 'form',
      Pass() => 'other',
      Fail(:final issues) => issues.single.code,
    };

    for (final (contentType, expected) in table) {
      test('Content-Type: $contentType gives $expected', () => expect(result(contentType), expected));
    }

    test('415 gives the received type and the supported types', () {
      final issue = registry.forContentType('text/plain').issuesOrNull!.single;
      expect(issue.status, 415);
      expect(issue.params, {
        'received': 'text/plain',
        'supported': [
          'application/json',
          'application/*+json',
          'application/cbor',
          'application/x-www-form-urlencoded',
        ],
      });
    });

    test('a codec that cannot decode is not used for a request', () {
      final encodeOnly = CodecRegistry(const [_EncodeOnly()], fallback: json);
      expect(encodeOnly.forContentType('text/csv').issuesOrNull!.single.code, 'cadence.unsupported_media_type');
      expect(encodeOnly.available, ['text/csv']);
      expect(encodeOnly.supported, isEmpty);
    });
  });
}

final class _EncodeOnly extends FakeCborCodec {
  const _EncodeOnly();

  @override
  MediaType get mediaType => const MediaType('text', 'csv');

  @override
  bool get canDecode => false;
}
