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
}) => idempotencyKeyOf(declaration, values, acceptBareToken: bare);

Checked<int> readAmount(RequestReader r) {
  final body = r.body(const ObjectRule(_amount));
  return r.build(() => body.value);
}

Checked<int> _amount(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  return f.build(() => amount.value);
}

Checked<String> readEvent(RequestReader r) {
  final body = r.body(const ObjectRule(_event));
  return r.build(() => body.value);
}

Checked<String> _event(ObjectReader f) {
  final id = f.required('id', const TextRule());
  final amount = f.required('amount', const Integer(min: 1));
  return f.build(() => '${id.value}:${amount.value}');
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
          incoming: const RequestContract<int>(name: 'IncomingAmount', read: readAmount, body: .required),
          authentication: .none,
          idempotency: idempotency,
          responses: const {204: ResponseSpec.empty()},
        ),
        (deps) => FakeHandler(deps),
      ),
    Route.of(
      const Endpoint<String>(
        name: 'PostEvent',
        method: HttpMethod.post,
        path: '/events',
        incoming: RequestContract<String>(name: 'IncomingEvent', read: readEvent, body: .required),
        authentication: .none,
        idempotency: Idempotency.required(key: IdempotencyKeySource.body('id'), scope: _byClient),
        responses: {204: ResponseSpec.empty()},
      ),
      (deps) => FakeHandler(deps),
    ),
  ],
  deps: 'deps',
);

/// Builds an app whose endpoint takes no body, but reads the idempotency key from the body.
Checked<App<String, String>> bodyKeyWithNoBody() => App.build<String, String>(
  routes: [
    Route.of(
      const Endpoint<int>(
        name: 'PostPing',
        method: HttpMethod.post,
        path: '/ping',
        incoming: RequestContract<int>(name: 'IncomingPing', read: _ping),
        authentication: .none,
        idempotency: Idempotency.required(key: IdempotencyKeySource.body('id'), scope: _byClient),
        responses: {204: ResponseSpec.empty()},
      ),
      (deps) => FakeHandler(deps),
    ),
  ],
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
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

    for (final (name, values) in [
      ('a string that is not complete', ['"$key']),
      ('a text after the string', ['"$key"x']),
      ('a bad escape', [r'"0123456789abcdef\n"']),
      ('two values', ['"$key"', '"$key"']),
    ]) {
      test('$name is not a key', () {
        expect(issuesOf(read(values)), [('cadence.invalid_format', '/header/idempotency-key')]);
      });
    }

    test('a key must have 16 to 255 printable ASCII characters', () {
      expect(issuesOf(read(['"short"'])), [('cadence.too_small', '/header/idempotency-key')]);
      expect(issuesOf(read(['"${'k' * 256}"'])), [('cadence.too_large', '/header/idempotency-key')]);
      expect(issuesOf(read(['"0123456789abcdefé"'])), [('cadence.invalid_format', '/header/idempotency-key')]);
    });

    test('no key is Required for required, null for optional, and the other modes ignore the header', () {
      expect(issuesOf(read(const [])), [('cadence.required', '/header/idempotency-key')]);
      expect(issuesOf(read(const ['  '])), [('cadence.required', '/header/idempotency-key')]);
      expect(read(const [], declaration: const Idempotency.optional()), isPass(isNull));
      expect(read(const ['bad'], declaration: .none), isPass(isNull));
      expect(read(const ['bad'], declaration: const Idempotency.notApplicable(reason: 'test')), isPass(isNull));
    });
  });

  group('idempotencyKeyFrom', () {
    RequestParts parts({Object? body, Map<String, List<String>> headers = const {}}) => RequestParts(
      path: const {},
      query: const {},
      headers: headers,
      cookies: const {},
      body: body == null ? null : DecodedBody(body),
    );
    const byBody = Idempotency.required(key: IdempotencyKeySource.body('id'));

    test('a body key is the text of the field, and a short id of a provider is correct', () {
      expect(idempotencyKeyFrom(byBody, parts(body: {'id': 'evt_1'}), acceptBareToken: true), isPass('evt_1'));
    });

    test('a body key that is missing, or not a text, has an issue at /body/<field>', () {
      Checked<String?> from(Object? body, [Idempotency declaration = byBody]) =>
          idempotencyKeyFrom(declaration, parts(body: body), acceptBareToken: true);
      expect(issuesOf(from({'type': 'x'})), [('cadence.required', '/body/id')]);
      expect(issuesOf(from(const ['evt_1'])), [('cadence.required', '/body/id')]);
      expect(issuesOf(from({'id': 7})), [('cadence.type_mismatch', '/body/id')]);
      expect(issuesOf(from({'id': ''})), [('cadence.too_small', '/body/id')]);
      expect(from({'type': 'x'}, const Idempotency.optional(key: IdempotencyKeySource.body('id'))), isPass(isNull));
    });

    test('a header source reads that header', () {
      const byHeader = Idempotency.required(key: IdempotencyKeySource.header('X-GitHub-Delivery'));
      final read = idempotencyKeyFrom(
        byHeader,
        parts(
          headers: {
            'x-github-delivery': [key],
          },
        ),
        acceptBareToken: true,
      );
      expect(read, isPass(key));
      expect(issuesOf(idempotencyKeyFrom(byHeader, parts(), acceptBareToken: true)), [
        ('cadence.required', '/header/x-github-delivery'),
      ]);
    });
  });

  group('a key in the body', () {
    test('the same event two times runs the handler one time, and the second is a replay', () async {
      final shop = app();
      final first = await shop.send(MkRequest.post('/events', data: {'id': 'evt_1', 'amount': 5}));
      expect(first, hasStatus(204));
      final second = await shop.send(MkRequest.post('/events', data: {'amount': 5, 'id': 'evt_1'}));
      expect(second, allOf(hasStatus(204), hasHeader('idempotent-replayed', ['true'])));
      expect(second.trace, haltedAt(.checkIdempotency));
    });

    test('the same id with another body is IdempotencyKeyReused at /body/id', () async {
      final shop = app();
      await shop.send(MkRequest.post('/events', data: {'id': 'evt_1', 'amount': 5}));
      final reused = await shop.send(MkRequest.post('/events', data: {'id': 'evt_1', 'amount': 6}));
      expect(reused, allOf(hasStatus(422), hasIssue(code: IdempotencyKeyReused.info.code, pointer: '/body/id')));
    });

    test('an event with no id is one issue at /body/id, with the other issues of the body', () async {
      final res = await app().send(MkRequest.post('/events', data: {'amount': 0}));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'cadence.required', pointer: '/body/id'),
          hasIssue(code: 'cadence.too_small', pointer: '/body/amount'),
        ]),
      );
    });
  });

  test('App.build fails for a key in the body of an endpoint that takes no body', () {
    final built = bodyKeyWithNoBody();
    expect(
      built.issuesOrNull!.map((issue) => issue.kind),
      contains(const Inconsistent(['incoming.body', 'idempotency.key'], 'body_key_needs_body')),
    );
  });

  test('the fingerprint leaves out a header key, and keeps a body key as a part of the body', () {
    RequestParts parts(String key, Object? body) => RequestParts(
      path: const {},
      query: const {},
      headers: {
        'idempotency-key': [key],
      },
      cookies: const {},
      body: DecodedBody(body),
    );
    final byHeader = app().app.routes.firstWhere((route) => route.endpoint.name == 'Postrequired').endpoint;
    expect(
      idempotencyFingerprint(byHeader, parts('a' * 16, {'amount': 1})),
      idempotencyFingerprint(byHeader, parts('b' * 16, {'amount': 1})),
    );
    final byBody = app().app.routes.firstWhere((route) => route.endpoint.name == 'PostEvent').endpoint;
    expect(
      idempotencyFingerprint(byBody, parts('a' * 16, {'id': 'evt_1'})),
      isNot(idempotencyFingerprint(byBody, parts('a' * 16, {'id': 'evt_2'}))),
    );
  });

  group('the engine reads the key in from_content', () {
    test('a correct key passes', () async {
      final res = await app().send(
        MkRequest.post('/required', data: {'amount': 5}).header('idempotency-key', '"$key"'),
      );
      expect(res, hasStatus(204));
    });

    test('a missing key comes back in one 422 with the issues of the body', () async {
      final res = await app().send(MkRequest.post('/required', data: {'amount': 0}));
      expect(res, hasStatus(422));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'cadence.too_small', pointer: '/body/amount'),
          hasIssue(code: 'cadence.required', pointer: '/header/idempotency-key'),
        ]),
      );
      expect(res.trace, haltedAt(.fromContent));
    });

    test('an optional key uses the header of the declaration, and a request with no key passes', () async {
      final bad = await app().send(MkRequest.post('/optional', data: {'amount': 5}).header('x-request-key', 'short'));
      expect(bad, hasIssue(code: 'cadence.too_small', pointer: '/header/x-request-key'));
      expect(await app().send(MkRequest.post('/optional', data: {'amount': 5})), hasStatus(204));
    });
  });
}

Checked<int> _ping(RequestReader r) => r.build(() => 1);
