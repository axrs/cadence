import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart' show MkClock;
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const incoming = RequestContract<String>(name: 'Incoming', read: readNothing);

/// The root of the test app. The dependencies of a request come from it.
final class Root {
  const Root(this.name);

  final String name;
}

/// An authenticator that gives the next [outcome], and keeps the dependencies that it got.
final class FakeAuthenticator implements Authenticator<String> {
  FakeAuthenticator(this.outcome);

  AuthOutcome outcome;
  final List<String> deps = [];

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String deps) async {
    this.deps.add(deps);
    return outcome;
  }
}

Route<Object?, String> route(
  String path,
  Authentication authentication, {
  Access access = .none,
  Authenticator<String>? authenticator,
}) => Route.of(
  Endpoint<String>(
    name: 'Get${path.hashCode}',
    method: HttpMethod.get,
    path: path,
    incoming: incoming,
    authentication: authentication,
    access: access,
    responses: const {},
  ),
  (deps) => FakeHandler(deps),
  authenticator: authenticator,
);

Identity identity({Set<String> scopes = const {}, CredentialKind kind = .user, DateTime? at}) =>
    Identity(subject: 'usr_1', issuer: 'test', kind: kind, scopes: scopes, authenticatedAt: at);

final open = route('/open', .none);
final optional = route('/optional', .optional);
final required = route('/required', .required);
final scoped = route(
  '/scoped',
  .required,
  access: const Access(scopes: {'orders:write', 'orders:read'}, credentials: {.user}),
);

final fresh = route(
  '/fresh',
  .required,
  access: const Access(scopes: {'refunds:write'}, freshAuth: Duration(minutes: 10)),
);

App<Root, String> app(FakeAuthenticator authenticator, {Clock clock = const Clock.system()}) => App.build<Root, String>(
  routes: [open, optional, required, scoped, fresh],
  root: const Root('shop'),
  unbound: (root) => 'deps of ${root.name}',
  authenticator: authenticator,
  clock: clock,
).valueOrNull!;

RawRequest get(String path) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

List<Object?> codesOf(RawResponse response) => [
  for (final issue in (jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List) (issue as Map)['code'],
];

/// The answer of `is_authorized` in [trace].
Answer? answerOf(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(node: Node.isAuthorized, :final answer)) answer,
].singleOrNull;

/// Builds an app with the one [route], and gives the result of `App.build`.
Checked<App<Root, String>> buildWith(Route<Object?, String> route) => App.build<Root, String>(
  routes: [route],
  root: const Root('shop'),
  unbound: (root) => 'deps',
  work: const UnitOfWork.none(reason: 'a test'),
  authenticator: FakeAuthenticator(const Anonymous()),
);

void main() {
  for (final authentication in [Authentication.optional, Authentication.none]) {
    for (final access in const [
      Access(scopes: {'orders:read'}),
      Access(credentials: {.machine}),
      Access(freshAuth: Duration(minutes: 5)),
    ]) {
      test('App.build refuses $access on a route with $authentication', () {
        final built = buildWith(route('/loose', authentication, access: access));
        expect(
          [...?built.issuesOrNull?.map((issue) => issue.kind)],
          [
            const Inconsistent(['access', 'authentication'], 'access_without_authentication'),
          ],
        );
      });
    }
  }

  test('App.build accepts permissions on an optional route, because the gates of the handler check them', () {
    final built = buildWith(route('/loose', .optional, access: const Access(permissions: {'orders.read'})));
    expect(built, isA<Pass<Object?>>());
  });

  test('Authentication.none does not call the authenticator', () async {
    final authenticator = FakeAuthenticator(Refused(Issues.single(const AuthenticationInvalid('expired'))));
    final handled = await app(authenticator).handle(get('/open'));
    expect(handled.response.status, 204);
    expect(answerOf(handled.trace), Answer.skipped);
    expect(authenticator.deps, isEmpty);
  });

  test('the authenticator gets the dependencies that unbound makes from the root', () async {
    final authenticator = FakeAuthenticator(const Anonymous());
    await app(authenticator).handle(get('/optional'));
    expect(authenticator.deps, ['deps of shop']);
  });

  group('an anonymous caller', () {
    test('passes an optional endpoint', () async {
      final handled = await app(FakeAuthenticator(const Anonymous())).handle(get('/optional'));
      expect((handled.response.status, answerOf(handled.trace)), (204, Answer.pass));
    });

    test('gets the challenges of the authenticator with a 401', () async {
      final challenged = FakeAuthenticator(const Anonymous(challenges: ['Bearer realm="shop"', 'Basic realm="shop"']));
      final required = await app(challenged).handle(get('/required'));
      expect(required.response.headers.values('www-authenticate'), ['Bearer realm="shop"', 'Basic realm="shop"']);
      final optional = await app(challenged).handle(get('/optional'));
      expect(optional.response.headers.values('www-authenticate'), isEmpty);
    });

    test('gets 401 from a required endpoint, and the trace halts at is_authorized', () async {
      final handled = await app(FakeAuthenticator(const Anonymous())).handle(get('/required'));
      expect(handled.response.status, 401);
      expect(codesOf(handled.response), ['cadence.authentication_required']);
      expect((handled.trace.terminalNode, answerOf(handled.trace)), (Node.isAuthorized, Answer.fail));
    });
  });

  group('a refused credential', () {
    for (final path in ['/optional', '/required']) {
      test('gives its 401 at $path, and the reason stays out of the response', () async {
        final refused = FakeAuthenticator(Refused(Issues.single(const AuthenticationInvalid('signature'))));

        final handled = await app(refused).handle(get(path));

        expect(handled.response.status, 401);
        expect(codesOf(handled.response), ['cadence.authentication_invalid']);
        expect(utf8.decode(handled.response.body.bytes!), isNot(contains('signature')));
      });
    }

    test('a 401 has the challenges, and the trace has the internal reason', () async {
      final refused = FakeAuthenticator(
        Refused(
          Issues.single(const AuthenticationInvalid('expired')),
          challenges: const ['Bearer error="invalid_token"'],
        ),
      );
      final handled = await app(refused).handle(get('/required'));
      expect(handled.response.headers.values('www-authenticate'), ['Bearer error="invalid_token"']);
      expect(
        handled.trace.steps
            .whereType<NoteRecorded>()
            .where((note) => note.key == 'auth.reason')
            .map((note) => note.value),
        ['expired'],
      );
    });

    test('an identity with warnings passes, and the trace has their codes', () async {
      final warned = FakeAuthenticator(
        Authenticated(identity(), warnings: Issues.single(const Unavailable())),
      );
      final handled = await app(warned).handle(get('/required'));
      expect(handled.response.status, 204);
      expect(
        handled.trace.steps.whereType<NoteRecorded>().where((note) => note.key == 'auth.warning').map((n) => n.value),
        ['cadence.unavailable'],
      );
    });

    test('a 403 has no challenge', () async {
      final refused = FakeAuthenticator(
        Refused(Issues.single(const IdentityUnresolvable()), challenges: const ['Bearer realm="shop"']),
      );
      final handled = await app(refused).handle(get('/required'));
      expect(handled.response.status, 403);
      expect(handled.response.headers.values('www-authenticate'), isEmpty);
    });

    test('gives 403 for an identity that the authenticator cannot resolve', () async {
      final refused = FakeAuthenticator(Refused(Issues.single(const IdentityUnresolvable())));
      expect((await app(refused).handle(get('/required'))).response.status, 403);
    });
  });

  group('an authenticated caller', () {
    test('passes, and the trace has the subject', () async {
      final handled = await app(FakeAuthenticator(Authenticated(identity()))).handle(get('/required'));
      expect((handled.response.status, answerOf(handled.trace)), (204, Answer.pass));
      expect(
        handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)),
        [('auth.subject', 'usr_1')],
      );
    });

    test('with all scopes and a user credential passes the scoped endpoint', () async {
      final authenticated = FakeAuthenticator(Authenticated(identity(scopes: {'orders:read', 'orders:write', 'x'})));
      expect((await app(authenticated).handle(get('/scoped'))).response.status, 204);
    });

    test('with a missing scope gets 403 InsufficientScope with the scopes', () async {
      final handled = await app(
        FakeAuthenticator(Authenticated(identity(scopes: {'orders:read'}))),
      ).handle(get('/scoped'));
      expect(handled.response.status, 403);
      final issue = ((jsonDecode(utf8.decode(handled.response.body.bytes!)) as Map)['issues'] as List).single as Map;
      expect(issue['code'], 'cadence.insufficient_scope');
      expect(issue['params'], {
        'required': ['orders:read', 'orders:write'],
        'granted': ['orders:read'],
      });
    });

    test('with a machine credential and a missing scope gets both issues in one 403', () async {
      final handled = await app(
        FakeAuthenticator(Authenticated(identity(kind: .machine))),
      ).handle(get('/scoped'));
      expect(handled.response.status, 403);
      expect(codesOf(handled.response), ['cadence.insufficient_scope', 'cadence.forbidden']);
    });
  });

  group('freshAuth', () {
    test('uses the clock of the app', () async {
      final clock = MkClock(DateTime.utc(2030));
      final caller = identity(scopes: {'refunds:write'}, at: clock.now());
      final built = app(FakeAuthenticator(Authenticated(caller)), clock: clock);
      expect((await built.handle(get('/fresh'))).response.status, 204);
      clock.advance(const Duration(minutes: 11));
      expect((await built.handle(get('/fresh'))).response.status, 401);
    });

    test('a recent authentication passes', () async {
      final recent = identity(scopes: {'refunds:write'}, at: DateTime.now().toUtc());
      expect((await app(FakeAuthenticator(Authenticated(recent))).handle(get('/fresh'))).response.status, 204);
    });

    for (final (name, caller) in [
      ('an old authentication', identity(at: DateTime.now().toUtc().subtract(const Duration(minutes: 11)))),
      ('an unknown time of authentication', identity()),
    ]) {
      test('$name is a 401 with the step-up challenge, before the scopes', () async {
        final handled = await app(FakeAuthenticator(Authenticated(caller))).handle(get('/fresh'));

        expect(handled.response.status, 401);
        expect(codesOf(handled.response), ['cadence.insufficient_user_authentication']);
        expect(handled.response.headers.values('www-authenticate'), [
          'Bearer error="insufficient_user_authentication", max_age=600',
        ]);
      });
    }
  });

  test('the authenticator of the route replaces the authenticator of the app', () async {
    final webhook = route(
      '/webhook',
      .required,
      authenticator: FakeAuthenticator(Authenticated(identity(kind: .webhook))),
    );
    final built = App.build<Root, String>(
      routes: [webhook],
      root: const Root('shop'),
      unbound: (root) => root.name,
      authenticator: FakeAuthenticator(const Anonymous()),
    ).valueOrNull!;
    expect((await built.handle(get('/webhook'))).response.status, 204);
  });

  test('an authenticator that throws gives a 500 at the safety net', () async {
    final built = App.build<Root, String>(
      routes: [required],
      root: const Root('shop'),
      unbound: (root) => root.name,
      authenticator: ThrowingAuthenticator(),
    ).valueOrNull!;
    final handled = await built.handle(get('/required'));
    expect((handled.response.status, handled.trace.terminalNode), (500, Node.safetyNet));
  });

  group('unbound', () {
    test('without unbound, a root that is a D is the dependencies of each request', () async {
      final authenticator = FakeAuthenticator(const Anonymous());
      final built = App.build<String, String>(
        routes: [optional],
        root: 'the root',
        authenticator: authenticator,
      ).valueOrNull!;
      await built.handle(get('/optional'));
      expect(authenticator.deps, ['the root']);
    });

    test('without unbound, a root that is not a D fails the build at /settings/unbound', () {
      final result = App.build<Root, String>(routes: [open], root: const Root('shop'));
      final issue = result.issuesOrNull!.errors.single;
      expect((issue.code, issue.at.pointer), ('cadence.required', '/settings/unbound'));
      expect((issue.hint! as Because).reason, startsWith('unbound: the root is a Root, not a String.'));
    });
  });
}

final class ThrowingAuthenticator implements Authenticator<String> {
  @override
  Future<AuthOutcome> authenticate(RawRequest request, String deps) => throw StateError('broken');
}
