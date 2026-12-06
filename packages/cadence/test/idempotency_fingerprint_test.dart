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
  return r.build(() => (orderId.value, notify.value, reason.value, key.value, body.value));
}

const _incoming = RequestContract<Object?>(name: 'IncomingRefund', read: _read, body: .required);

const _refund = Endpoint<Object?>(
  name: 'CreateRefund',
  method: HttpMethod.post,
  path: '/orders/:orderId/refunds',
  incoming: _incoming,
  authentication: .required,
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
        authentication: .required,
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

    test('a query parameter that the contract reads counts', () {
      final notify = fingerprint(
        query: {
          'notify': ['yes'],
        },
      );
      expect(notify, isNot(fingerprint()));
    });

    test('a header that the contract reads counts', () {
      final reason = fingerprint(
        headers: {
          'x-reason': ['late'],
        },
      );
      expect(reason, isNot(fingerprint()));
    });

    test('the name of a header counts in lower case', () {
      final upper = fingerprint(
        headers: {
          'X-Reason': ['late'],
        },
      );
      final lower = fingerprint(
        headers: {
          'x-reason': ['late'],
        },
      );
      expect(upper, lower);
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

  group('idempotencyScopedKeyOf', () {
    const parts = RequestParts(
      headers: {
        'x-client-id': ['cli_9'],
      },
    );
    const identity = Identity(subject: 'usr_1', issuer: 'test', kind: .user);

    test('uses the issuer, the tenant and the subject of the identity, and the name of the endpoint', () {
      expect(
        idempotencyScopedKeyOf(_refund, parts, 'k1-0123456789abcdef', identity: identity),
        const IdempotencyScopedKey(
          subject: '["test",null,"usr_1"]',
          endpoint: 'CreateRefund',
          key: 'k1-0123456789abcdef',
        ),
      );
    });

    test('a caller in another tenant or of another issuer gets another key', () {
      String? subjectOf(Identity caller) =>
          idempotencyScopedKeyOf(_refund, parts, 'k1-0123456789abcdef', identity: caller)?.subject;
      final subjects = {
        subjectOf(identity),
        subjectOf(const Identity(subject: 'usr_1', issuer: 'test', kind: .user, tenant: 't_a')),
        subjectOf(const Identity(subject: 'usr_1', issuer: 'test', kind: .user, tenant: 't_b')),
        subjectOf(const Identity(subject: 'usr_1', issuer: 'other', kind: .user)),
      };
      expect(subjects, hasLength(4));
    });

    test('is null with no identity, if the scope uses the caller', () {
      expect(idempotencyScopedKeyOf(_refund, parts, 'k1-0123456789abcdef'), isNull);
    });

    test('IdempotencyScope.by gives the subject from the parts, also for an authenticated caller', () {
      const byClient = Endpoint<Object?>(
        name: 'CreateRefund',
        method: HttpMethod.post,
        path: '/orders/:orderId/refunds',
        incoming: _incoming,
        authentication: .none,
        idempotency: Idempotency.required(scope: IdempotencyScope.by(_clientId, name: 'client_id')),
        responses: {201: ResponseSpec.empty()},
      );
      expect(idempotencyScopedKeyOf(byClient, parts, 'k1-0123456789abcdef', identity: identity)?.subject, 'cli_9');
      expect(idempotencyScopedKeyOf(byClient, parts, 'k1-0123456789abcdef')?.subject, 'cli_9');
      expect(byClient.idempotency.toString(), contains('by client_id'));
    });
  });
}

String _clientId(RequestParts parts) => parts.headers['x-client-id']?.first ?? '';
