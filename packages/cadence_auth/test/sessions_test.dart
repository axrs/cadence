import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const _text = Contract<String>(name: 'Text', schema: TextRule(), toData: _same);

String _same(String text) => text;

Checked<int> _readNothing(RequestReader r) => r.build(() => 0);

const _incoming = RequestContract(name: 'IncomingNothing', read: _readNothing);

const _login = Endpoint.post(
  '/login',
  name: 'Login',
  incoming: _incoming,
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

const _me = Endpoint.get(
  '/me',
  name: 'Me',
  incoming: _incoming,
  authentication: .required,
  responses: {200: ResponseSpec.of(_text)},
);

const _logout = Endpoint.post(
  '/logout',
  name: 'Logout',
  incoming: _incoming,
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

final class _Login extends ActionHandler<int> {
  const _Login(this.sessions);

  final Sessions sessions;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async => Reply.from(
    await sessions.start('usr_1', data: {'token': 'upstream-1'}, replacing: ctx.identity),
    (started) => const Reply.noContent().cookie(started.cookie),
  );
}

final class _Me extends ActionHandler<int> {
  const _Me();

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    final identity = ctx.identity!;
    return Reply.ok(_text.of('${identity.subject} ${identity.sessionData['token']} ${identity.user}'));
  }
}

final class _Logout extends ActionHandler<int> {
  const _Logout(this.sessions);

  final Sessions sessions;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async =>
      Reply.from(await sessions.end(ctx.identity), (cookie) => const Reply.noContent().cookie(cookie));
}

/// Gives the id in the `Set-Cookie` header of [res].
String _idOf(MkResponse res) {
  final header = res.headers.first('set-cookie')!;
  return header.substring(header.indexOf('=') + 1, header.indexOf(';'));
}

void main() {
  late MkClock clock;
  late InMemorySessionStore store;
  late Sessions sessions;
  late MkApp<Sessions> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 13, 9));
    store = InMemorySessionStore();
    sessions = Sessions(
      store: store,
      idle: const Duration(minutes: 30),
      absolute: const Duration(hours: 2),
      clock: clock,
      random: Random(1),
    );
    app = MkApp<Sessions>(
      routes: [
        const Route.of(_login, _Login.new),
        Route.of(_me, (_) => const _Me()),
        const Route.of(_logout, _Logout.new),
      ],
      deps: sessions,
      authenticator: sessions.authenticator(resolve: (subject, _) async => Pass('user:$subject')),
      work: const UnitOfWork.none(reason: 'the sessions are in memory'),
      clock: clock,
    );
  });

  Future<MkResponse> me(String id) => app.send(MkRequest.get('/me').cookie('__Host-session', id));

  group('a login', () {
    late MkResponse login;
    late String id;
    setUp(() async {
      login = await app.send(MkRequest.post('/login'));
      id = _idOf(login);
    });

    test('sets a secure cookie with a new session id, and is not cached', () {
      expect(login, hasStatus(204));
      expect(login, hasHeader('cache-control', ['no-store']));
      expect(Session.isId(id), isTrue);
      expect(
        login.headers.first('set-cookie'),
        '__Host-session=$id; Path=/; Max-Age=7200; Secure; HttpOnly; SameSite=Lax',
      );
    });

    test('keeps only the hash of the id in the store', () async {
      expect(store.size, 1);
      expect((await store.find(SessionHash(id), now: clock.now())).valueOrNull, isNull);
    });

    test('the cookie authenticates the next request', () async {
      expect(await me(id), hasData('usr_1 upstream-1 user:usr_1'));
    });
  });

  test('a login gives a new id, and removes the session of the caller', () async {
    final first = _idOf(await app.send(MkRequest.post('/login')));
    final second = _idOf(await app.send(MkRequest.post('/login').cookie('__Host-session', first)));
    expect(second, isNot(first));
    expect(await me(first), hasStatus(401));
    expect(await me(second), hasStatus(200));
    expect(store.size, 1);
  });

  test('a session ends after the idle time, and a use moves the idle end', () async {
    final id = _idOf(await app.send(MkRequest.post('/login')));
    clock.advance(const Duration(minutes: 20));
    expect(await me(id), hasStatus(200));
    clock.advance(const Duration(minutes: 29));
    expect(await me(id), hasStatus(200));
    clock.advance(const Duration(minutes: 30));
    expect(await me(id), hasStatus(401));
  });

  test('a session ends at the absolute end, also with each use', () async {
    final id = _idOf(await app.send(MkRequest.post('/login')));
    await Future.forEach([1, 2, 3, 4, 5], (_) async {
      clock.advance(const Duration(minutes: 20));
      expect(await me(id), hasStatus(200));
    });
    clock.advance(const Duration(minutes: 20));
    expect(await me(id), hasStatus(401));
    expect((await sessions.purge()).valueOrNull, 1);
  });

  test('a logout removes the session and the cookie', () async {
    final id = _idOf(await app.send(MkRequest.post('/login')));
    final logout = await app.send(MkRequest.post('/logout').cookie('__Host-session', id));
    expect(logout, hasHeader('set-cookie', [startsWith('__Host-session=; Path=/; Max-Age=0;')]));
    expect(await me(id), hasStatus(401));
    expect(store.size, 0);
  });

  test('a write from another site gets 403, and keeps the session', () async {
    final id = _idOf(await app.send(MkRequest.post('/login')));
    final logout = MkRequest.post('/logout').cookie('__Host-session', id).header('sec-fetch-site', 'cross-site');
    expect(await app.send(logout), hasIssue(code: 'cadence.cross_site_request'));
    expect(await me(id), hasStatus(200));
  });

  test('a cookie that is not an id, or an unknown id, is anonymous', () async {
    expect(await me('x'), hasStatus(401));
    expect(await me(Session.newId()), hasStatus(401));
    expect(await app.send(MkRequest.post('/logout').cookie('__Host-session', 'x')), hasStatus(204));
  });

  test('a rotation gives a new id and keeps the session', () async {
    final id = _idOf(await app.send(MkRequest.post('/login')));
    final identity =
        (await sessions.authenticator<Sessions>().authenticate(
                  MkRequest.get('/me').cookie('__Host-session', id).toRaw().valueOrNull!,
                  sessions,
                )
                as Authenticated)
            .identity;
    final rotated = (await sessions.rotate(identity, data: {'token': 'upstream-2'})).valueOrNull!;
    expect(rotated.id, isNot(id));
    expect(await me(id), hasStatus(401));
    expect(await me(rotated.id), hasData('usr_1 upstream-2 user:usr_1'));
    expect(await sessions.rotate(identity), isA<Fail<StartedSession>>());
  });

  test('data that is not Data gives a Fail', () async {
    expect(await sessions.start('usr_1', data: {'a': Object()}), isA<Fail<StartedSession>>());
    expect(store.size, 0);
  });

  test('a cookie that is not correct gives a Fail, and the store does not change', () async {
    final old = (await sessions.start('usr_1')).valueOrNull!;
    final request = MkRequest.get('/me').cookie('__Host-session', old.id).toRaw().valueOrNull!;
    final outcome = await sessions.authenticator<Object?>().authenticate(request, null);
    final identity = (outcome as Authenticated).identity;
    final broken = Sessions(store: store, cookie: const SessionCookie(secure: false), clock: clock);

    expect(await broken.start('usr_1', replacing: identity), isA<Fail<StartedSession>>());
    expect(await broken.rotate(identity), isA<Fail<StartedSession>>());
    expect(store.size, 1);
    expect((await store.find(old.session.hash, now: clock.now())).valueOrNull, isNotNull);
  });

  test('a failure of the store refuses the request', () async {
    final failing = SessionAuthenticator<Object?>(cookie: const SessionCookie(), store: _FailingStore());
    final outcome = await failing.authenticate(
      MkRequest.get('/me').cookie('__Host-session', Session.newId()).toRaw().valueOrNull!,
      null,
    );
    expect(outcome, isA<Refused>());
  });

  group('a store from the deps', () {
    late InMemorySessionStore other;

    setUp(() => other = InMemorySessionStore());

    RawRequest withCookie(String id) => MkRequest.get('/me').cookie('__Host-session', id).toRaw().valueOrNull!;

    test('withStore gives sessions with the same settings on the other store', () async {
      final copy = sessions.withStore(other);
      final started = (await copy.start('usr_1')).valueOrNull!;
      expect((other.size, store.size), (1, 0));
      expect(
        (copy.cookie, copy.idle, copy.absolute, copy.clock),
        (sessions.cookie, sessions.idle, sessions.absolute, clock),
      );
      expect(started.session.expiresAt, clock.now().add(const Duration(hours: 2)));
      final identity =
          (await sessions
                      .authenticator<SessionStore>(storeOf: (deps) => deps)
                      .authenticate(
                        withCookie(started.id),
                        other,
                      )
                  as Authenticated)
              .identity;
      expect((await copy.rotate(identity)).valueOrNull?.id, isNot(started.id));
      expect(await copy.purge(), isA<Pass<int>>());
    });

    test('the authenticator finds and touches the session in the store of the deps', () async {
      final started = (await sessions.withStore(other).start('usr_1')).valueOrNull!;
      final authenticator = sessions.authenticator<SessionStore>(storeOf: (deps) => deps);
      clock.advance(const Duration(minutes: 2));
      expect(await authenticator.authenticate(withCookie(started.id), other), isA<Authenticated>());
      final touched = (await other.find(started.session.hash, now: clock.now())).valueOrNull!;
      expect(touched.touchedAt, clock.now());
      expect(await authenticator.authenticate(withCookie(started.id), store), isA<Anonymous>());
    });

    test('if the touch fails, the authenticator keeps the session, with the issues as warnings', () async {
      final started = (await sessions.withStore(other).start('usr_1')).valueOrNull!;
      final authenticator = sessions.authenticator<SessionStore>(storeOf: (deps) => deps);
      final noTouch = _NoTouchStore(other);
      expect(await authenticator.authenticate(withCookie(started.id), noTouch), isA<Authenticated>());
      clock.advance(const Duration(minutes: 2));
      final outcome = await authenticator.authenticate(withCookie(started.id), noTouch);
      expect(outcome, isA<Authenticated>().having((a) => a.warnings, 'warnings', isNotNull));
      expect((outcome as Authenticated).identity.subject, 'usr_1');
    });
  });
}

/// A store that finds the sessions of [inner], but fails each other call.
final class _NoTouchStore extends _FailingStore {
  _NoTouchStore(this.inner);

  /// The store that finds the sessions.
  final InMemorySessionStore inner;

  @override
  Future<Checked<Session?>> find(String hash, {required DateTime now}) => inner.find(SessionHash(hash), now: now);
}

/// A store that fails each call.
base class _FailingStore implements SessionStore {
  static final _down = Fail<Never>(Issues.single(const Unavailable()));

  @override
  Future<Checked<void>> create(Session session) async => _down;

  @override
  Future<Checked<Session?>> find(String hash, {required DateTime now}) async => _down;

  @override
  Future<Checked<bool>> touch(String hash, {required DateTime now}) async => _down;

  @override
  Future<Checked<Session?>> rotate(
    String hash,
    String newHash, {
    required DateTime now,
    Map<String, Object?>? data,
  }) async => _down;

  @override
  Future<Checked<void>> delete(String hash) async => _down;

  @override
  Future<Checked<int>> purge({required DateTime now}) async => _down;
}
