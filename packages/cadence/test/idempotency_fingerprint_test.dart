import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// Reads the path parameter `orderId`, the query parameter `notify`, the headers `x-reason` and `idempotency-key`,
/// and a body.
Checked<Object?> _read(RequestReader r) {
  final orderId = r.path('orderId', const TextRule());
  final notify = r.query('notify', const TextRule());
  final reason = r.header('x-reason', const TextRule());
  // The contract also reads the key, for example for an audit row. The fingerprint must still leave it out.
  final key = r.header('idempotency-key', const TextRule());
  // The fingerprint reads only the description of the contract, so the body rule is not important here.
  final body = r.body(const TextRule());
  return r.build(() => (orderId(), notify(), reason(), key(), body()));
}

const _incoming = RequestContract<Object?>(name: 'IncomingRefund', read: _read, body: BodyRule.required);

const _refund = Endpoint<Object?>(
  name: 'CreateRefund',
  method: HttpMethod.post,
  path: '/orders/:orderId/refunds',
  incoming: _incoming,
  authentication: Authentication.required,
  idempotency: Idempotency.required(),
  responses: {201: ResponseSpec.empty()},
);

/// The fingerprint of a request to [endpoint] with the parts.
String fingerprint({
  Endpoint<Object?> endpoint = _refund,
  Map<String, String> path = const {'orderId': 'ord_1'},
  Map<String, List<String>> query = const {},
  Map<String, List<String>> headers = const {},
  Object? body = const {'amount': 100, 'type': 'full'},
  String? version,
}) => idempotencyFingerprint(
  endpoint,
  RequestParts(path: path, query: query, headers: headers, body: DecodedBody(body)),
  version: version,
);

void main() {
  group('idempotencyFingerprint', () {
    test('is 64 hexadecimal characters, and the same request gives the same value', () {
      expect(fingerprint(), matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(fingerprint(), fingerprint());
    });

    test('the sequence of the keys, the spelling of a number and the format of the body do not count', () {
      expect(fingerprint(body: {'type': 'full', 'amount': 100.0}), fingerprint());
      expect(
        fingerprint(body: {'type': 'full', 'amount': BigInt.from(100)}),
        fingerprint(),
      );
      expect(
        fingerprint(body: {'price': DataDecimal.parse('1.50').valueOrNull}),
        fingerprint(body: {'price': DataDecimal.parse('1.5').valueOrNull}),
      );
    });

    test('a different body, path parameter, version or endpoint gives a different value', () {
      final original = fingerprint();
      expect(fingerprint(body: {'amount': 101, 'type': 'full'}), isNot(original));
      expect(fingerprint(path: {'orderId': 'ord_2'}), isNot(original));
      expect(fingerprint(version: '2'), isNot(original));
      const other = Endpoint<Object?>(
        name: 'CreateRefundV2',
        method: HttpMethod.post,
        path: '/orders/:orderId/refunds',
        incoming: _incoming,
        authentication: Authentication.required,
        idempotency: Idempotency.required(),
        responses: {201: ResponseSpec.empty()},
      );
      expect(fingerprint(endpoint: other), isNot(original));
    });

    test('a text and a number with the same digits are different', () {
      expect(fingerprint(body: {'amount': '100', 'type': 'full'}), isNot(fingerprint()));
      expect(fingerprint(body: ['ab', 'c']), isNot(fingerprint(body: ['a', 'bc'])));
      expect(fingerprint(body: null), isNot(fingerprint(body: 'null')));
    });

    test('a query parameter or a header that the contract reads counts', () {
      expect(
        fingerprint(
          query: {
            'notify': ['yes'],
          },
        ),
        isNot(fingerprint()),
      );
      expect(
        fingerprint(
          headers: {
            'x-reason': ['late'],
          },
        ),
        isNot(fingerprint()),
      );
      expect(
        fingerprint(
          headers: {
            'X-Reason': ['late'],
          },
        ),
        fingerprint(
          headers: {
            'x-reason': ['late'],
          },
        ),
      );
    });

    test('a query parameter or a header that the contract does not read does not count', () {
      expect(
        fingerprint(
          query: {
            'utm_source': ['mail'],
          },
        ),
        fingerprint(),
      );
      expect(
        fingerprint(
          headers: {
            'user-agent': ['curl/8'],
            'traceparent': ['00-ab'],
          },
        ),
        fingerprint(),
      );
    });

    test('the header of the idempotency key does not count', () {
      expect(
        fingerprint(
          headers: {
            'idempotency-key': ['8e03978e-40d5-43e8-bc93-6894a57f9324'],
          },
        ),
        fingerprint(),
      );
    });

    test('bytes, times and decimals are part of the value', () {
      Object? body(int last) => {
        'file': DataBytes(Uint8List.fromList([1, 2, last])),
        'at': DataTimestamp(DateTime.utc(2026, 12, 7)),
      };
      expect(fingerprint(body: body(3)), isNot(fingerprint(body: body(4))));
      expect(
        fingerprint(body: {'at': DataTimestamp(DateTime.utc(2026, 12, 7))}),
        isNot(fingerprint(body: {'at': DataTimestamp(DateTime.utc(2026, 12, 8))})),
      );
    });
  });

  test('idempotencyScopedKeyOf uses the subject of the identity and the name of the endpoint', () {
    const identity = Identity(subject: 'usr_1', issuer: 'test', kind: CredentialKind.user);
    expect(
      idempotencyScopedKeyOf(identity, _refund, 'k1-0123456789abcdef'),
      const IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef'),
    );
  });
}
