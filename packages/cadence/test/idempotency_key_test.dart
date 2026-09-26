import 'package:cadence/cadence.dart';
import 'package:cadence/src/idempotency/idempotency_key.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

const key = '8e03978e-40d5-43e8-bc93-6894a57f9324';

/// The codes and the pointers of the issues of [result].
List<(String, String?)> issuesOf(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!) (issue.code, issue.pointer),
];

Checked<String?> read(
  List<String> values, {
  Idempotency declaration = const Idempotency.required(),
  bool bare = true,
}) => idempotencyKeyOf(values, declaration, acceptBareToken: bare);

Checked<int> readAmount(RequestReader r) {
  final body = r.body(const ObjectRule(_amount));
  return r.build(() => body());
}

Checked<int> _amount(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  return f.build(() => amount());
}

/// The scope of the keys of the test app. The endpoints have no authentication, so the scope gives one subject.
const _byClient = IdempotencyScope.by(_client, name: 'client');

String _client(RequestParts parts) => 'client';

/// An app with a `POST` for each mode of idempotency.
MkApp<String> app() => MkApp<String>(
  routes: [
    for (final (path, idempotency) in [
      ('/required', const Idempotency.required(scope: _byClient)),
      ('/optional', const Idempotency.optional(header: 'x-request-key', scope: _byClient)),
    ])
      Route.of(
        Endpoint<int>(
          name: 'Post${path.substring(1)}',
          method: HttpMethod.post,
          path: path,
          incoming: const RequestContract<int>(name: 'IncomingAmount', read: readAmount, body: BodyRule.required),
          authentication: Authentication.none,
          idempotency: idempotency,
          responses: const {204: ResponseSpec.empty()},
        ),
        (deps) => FakeHandler(deps),
      ),
  ],
  dependencies: 'deps',
);

void main() {
  group('idempotencyKeyOf', () {
    test('a Structured Field string gives its text, and \\" and \\ are escapes', () {
      expect(read(['"$key"']).valueOrNull, key);
      expect(read([r'"0123456789-\"quoted\"-\\"']).valueOrNull, r'0123456789-"quoted"-\');
    });

    test('a bare token is the key, if the policy accepts it', () {
      expect(read([key]).valueOrNull, key);
      expect(issuesOf(read([key], bare: false)), [('cadence.invalid_format', '/header/idempotency-key')]);
    });

    test('a string that is not complete, a bad escape, or two values are not a key', () {
      for (final values in [
        ['"$key'],
        ['"$key"x'],
        [r'"0123456789abcdef\n"'],
        ['"$key"', '"$key"'],
      ]) {
        expect(issuesOf(read(values)), [('cadence.invalid_format', '/header/idempotency-key')], reason: '$values');
      }
    });

    test('a key must have 16 to 255 printable ASCII characters', () {
      expect(issuesOf(read(['"short"'])), [('cadence.too_small', '/header/idempotency-key')]);
      expect(issuesOf(read(['"${'k' * 256}"'])), [('cadence.too_large', '/header/idempotency-key')]);
      expect(issuesOf(read(['"0123456789abcdefé"'])), [('cadence.invalid_format', '/header/idempotency-key')]);
    });

    test('no key is Required for required, null for optional, and the other modes ignore the header', () {
      expect(issuesOf(read(const [])), [('cadence.required', '/header/idempotency-key')]);
      expect(issuesOf(read(const ['  '])), [('cadence.required', '/header/idempotency-key')]);
      expect(read(const [], declaration: const Idempotency.optional()), isPass(isNull));
      expect(read(const ['bad'], declaration: Idempotency.none), isPass(isNull));
      expect(read(const ['bad'], declaration: const Idempotency.notApplicable(reason: 'test')), isPass(isNull));
    });
  });

  group('the engine reads the key in from_content', () {
    test('a correct key passes', () async {
      final res = await app().send(
        MkRequest.post('/required', data: {'amount': 5}).header('idempotency-key', '"$key"'),
      );
      expect(res, hasStatus(204));
    });

    test('a missing key comes back in one 400 with the issues of the body', () async {
      final res = await app().send(MkRequest.post('/required', data: {'amount': 0}));
      expect(res, hasStatus(400));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'cadence.too_small', pointer: '/body/amount'),
          hasIssue(code: 'cadence.required', pointer: '/header/idempotency-key'),
        ]),
      );
      expect(res.trace, haltedAt(Node.fromContent));
    });

    test('an optional key uses the header of the declaration, and a request with no key passes', () async {
      final bad = await app().send(MkRequest.post('/optional', data: {'amount': 5}).header('x-request-key', 'short'));
      expect(bad, hasIssue(code: 'cadence.too_small', pointer: '/header/x-request-key'));
      expect(await app().send(MkRequest.post('/optional', data: {'amount': 5})), hasStatus(204));
    });
  });
}
