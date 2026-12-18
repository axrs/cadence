/// Browser sessions: a cookie with an opaque id, and a store that keeps the session on the server.
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The cookie that carries the id of a session.
///
/// The defaults are the safe defaults of `SetCookie`: the prefix `__Host-`, `Path=/`, `Secure`, `HttpOnly` and
/// `SameSite=Lax`. Thus the default cookie is `__Host-session`.
final class SessionCookie {
  /// Makes the cookie [name]. Give the name without the [prefix].
  const SessionCookie({
    this.name = 'session',
    this.prefix = .host,
    this.path = '/',
    this.domain,
    this.secure = true,
    this.sameSite = .lax,
  });

  /// The name of the cookie, without the prefix.
  final String name;

  /// The prefix of the name.
  final CookiePrefix prefix;

  /// The `Path` attribute.
  final String path;

  /// The `Domain` attribute, or `null`.
  final String? domain;

  /// Whether the cookie has `Secure`.
  final bool secure;

  /// The `SameSite` attribute.
  final SameSite sameSite;

  /// The name of the cookie with its prefix, for example `__Host-session`. A request has the cookie with this name.
  String get fullName => '${prefix.text}$name';

  /// Gives the id of the session in [request], or `null` if the request has no such cookie.
  String? read(RawRequest request) => request.cookies[fullName];

  /// Makes the cookie that gives the [id] to the browser for [maxAge]. This method does not throw.
  ///
  /// If a part of the cookie is not correct, gives a `Fail`, as `SetCookie.of` does.
  Checked<SetCookie> set(String id, {required Duration maxAge}) => SetCookie.of(
    name,
    id,
    prefix: prefix,
    path: path,
    domain: domain,
    maxAge: maxAge,
    secure: secure,
    sameSite: sameSite,
  );

  /// Makes the cookie that removes the id from the browser. This method does not throw.
  ///
  /// If a part of the cookie is not correct, gives a `Fail`, as `SetCookie.expire` does.
  Checked<SetCookie> expire() =>
      SetCookie.expire(name, prefix: prefix, path: path, domain: domain, secure: secure, sameSite: sameSite);

  @override
  String toString() => 'SessionCookie($fullName)';
}

/// A session that `Sessions` started or rotated: the `id` for the browser, the stored `session` and the `cookie`.
typedef StartedSession = ({String id, Session session, SetCookie cookie});

/// Starts, rotates and ends the sessions of browser callers. The app calls it in its login and logout handlers.
///
/// Each session has a new random id. The [store] keeps only the hash of the id. A session ends [idle] after its
/// last use, and [absolute] after the login.
///
/// If the store must write in the transaction of the request, make one `Sessions` for the process. Then in `bind`,
/// give the deps of each request a copy from [withStore], with the store of the transaction.
final class Sessions {
  /// Makes the sessions with the [store]. The [random] source must be cryptographically secure.
  Sessions({
    required this.store,
    this.cookie = const SessionCookie(),
    this.idle = const Duration(minutes: 30),
    this.absolute = const Duration(hours: 12),
    this.clock = const Clock.system(),
    Random? random,
  }) : _random = random ?? Random.secure();

  /// The store of the sessions.
  final SessionStore store;

  /// The cookie with the id.
  final SessionCookie cookie;

  /// The time without a use after which a session ends.
  final Duration idle;

  /// The time after the login at which a session ends, also if the caller uses it.
  final Duration absolute;

  /// The source of the current time.
  final Clock clock;

  final Random _random;

  /// Starts a session of the [subject] with the [data], with a new id. Call it after the login of the caller.
  ///
  /// If the caller had a session ([replacing], the identity of `SessionAuthenticator`), the method removes it. Thus
  /// a login always gives a new id, and an id that an attacker set before the login does not work. Each value of
  /// [data] must be Data. This method does not throw.
  ///
  /// If a value of [data] is not Data, the cookie is not correct, or the store fails, gives a `Fail`. For the first two,
  /// the store does not change.
  Future<Checked<StartedSession>> start(
    String subject, {
    Map<String, Object?> data = const {},
    Identity? replacing,
  }) async {
    if (!Data.isData(data)) return _notData();
    final id = Session.newId(random: _random);
    if (cookie.set(id, maxAge: absolute) case Fail(:final issues)) return Fail(issues);
    if (replacing?.sessionHash case final old?) {
      if (await store.delete(old) case Fail(:final issues)) return Fail(issues);
    }
    final now = clock.now();
    final session = Session(
      hash: Session.hashOf(id),
      subject: subject,
      createdAt: now,
      touchedAt: now,
      idle: idle,
      expiresAt: now.add(absolute),
      data: data,
    );
    return switch (await store.create(session)) {
      Fail(:final issues) => Fail(issues),
      Pass() => _started(id, session, now),
    };
  }

  /// Gives a new id to the session of [identity], and keeps the session. If you give [data], it replaces the data.
  ///
  /// Call it when the rights of the caller change, for example after a second factor. If the identity has no live
  /// session, the result is a `Fail` with `AuthenticationRequired`. If the cookie is not correct, the result is a `Fail`,
  /// and the store does not change. This method does not throw.
  Future<Checked<StartedSession>> rotate(Identity identity, {Map<String, Object?>? data}) async {
    if (data != null && !Data.isData(data)) return _notData();
    final hash = identity.sessionHash;
    if (hash == null) return Fail(Issues.single(const AuthenticationRequired()));
    final now = clock.now();
    final id = Session.newId(random: _random);
    if (cookie.set(id, maxAge: absolute) case Fail(:final issues)) return Fail(issues);
    return switch (await store.rotate(hash, Session.hashOf(id), now: now, data: data)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: null) => Fail(Issues.single(const AuthenticationRequired())),
      Pass(value: final session?) => _started(id, session, now),
    };
  }

  /// Removes the session of [identity], and gives the cookie that removes the id from the browser.
  ///
  /// If the identity has no session, the method only gives the cookie. This method does not throw.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<SetCookie>> end(Identity? identity) async {
    if (identity?.sessionHash case final hash?) {
      if (await store.delete(hash) case Fail(:final issues)) return Fail(issues);
    }
    return cookie.expire();
  }

  /// Removes each session that ended, and gives the count. Run it from time to time, for example in a scheduled job.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<int>> purge() => store.purge(now: clock.now());

  /// Gives a copy of these sessions that uses the [store]. The copy has the same cookie, ends, clock and random source.
  ///
  /// Use it in `bind`, with a store that writes in the transaction of the request.
  Sessions withStore(SessionStore store) =>
      Sessions(store: store, cookie: cookie, idle: idle, absolute: absolute, clock: clock, random: _random);

  /// Makes an authenticator that reads the cookie of these sessions.
  ///
  /// The authenticator uses the store of [storeOf] with the deps of the request. If [storeOf] is `null`, it uses the
  /// [store] of these sessions.
  SessionAuthenticator<D> authenticator<D>({ResolveUser<D>? resolve, SessionStore Function(D deps)? storeOf}) =>
      .new(cookie: cookie, store: store, storeOf: storeOf, resolve: resolve, clock: clock);

  Checked<StartedSession> _started(String id, Session session, DateTime now) =>
      cookie.set(id, maxAge: session.expiresAt.difference(now)).map((set) => (id: id, session: session, cookie: set));

  static Checked<StartedSession> _notData() => Fail(
    Issues.of(
      Issue(const ContractViolation('session data', direction: .outgoing), hint: const Because('A value is not Data.')),
    ),
  );

  @override
  String toString() => 'Sessions(${cookie.fullName})';
}

/// Authenticates a browser caller with the id of a session in a cookie.
///
/// The authenticator reads the [cookie], finds the live session with the hash of the id, and writes the time of the
/// use. It uses the store of [storeOf] with the deps of the request, or the [store] if [storeOf] is `null`. The
/// identity has:
///
/// - The subject of the session, and the kind `CredentialKind.user`.
/// - `authenticatedAt`: the time of the login.
/// - The scopes of [scopes].
/// - The claims `sessionHash` (the hash of the id) and `sessionData` (the data of the session). Read them with
///   `identity.sessionHash` and `identity.sessionData`.
/// - The user of [resolve], if you give one.
///
/// A request with no cookie, an id that is not correct, or a session that ended is `Anonymous`. A browser sends an
/// old cookie with each request. Thus an old cookie does not give `401` on an endpoint that does not need a caller.
/// A failure of the store is `Refused` with its issues.
///
/// The engine refuses a write from another site to each endpoint with this authenticator, with `403` and
/// `CrossSiteRequest` (see `CrossSiteWrites` of `SecurityPolicy`).
final class SessionAuthenticator<D> implements Authenticator<D>, ReadsCookies {
  /// Makes the authenticator.
  SessionAuthenticator({
    required this.cookie,
    required this.store,
    this.storeOf,
    this.resolve,
    this.scopes = noScopes,
    this.issuer = 'session',
    this.touchInterval = const Duration(minutes: 1),
    this.clock = const Clock.system(),
  });

  /// The cookie with the id.
  final SessionCookie cookie;

  /// The store of the sessions, if [storeOf] is `null`.
  final SessionStore store;

  /// Gives the store of the sessions from the deps of the request, for example a store that writes in the
  /// transaction of the request. If it is `null`, the authenticator uses [store].
  final SessionStore Function(D deps)? storeOf;

  /// Finds the user of the app for the subject, or `null`. If the result is `Pass(null)`, the caller gets `403`
  /// with `IdentityUnresolvable`.
  final ResolveUser<D>? resolve;

  /// Gives the scopes of a session.
  final Set<String> Function(Session session) scopes;

  /// The value of `Identity.issuer`.
  final String issuer;

  /// The shortest time between two writes of the last use of one session. Thus the idle end can be early by this
  /// time.
  final Duration touchInterval;

  /// The source of the current time.
  final Clock clock;

  /// The default of [scopes]: a session has no scopes.
  static Set<String> noScopes(Session session) => const {};

  /// Always `true`. Thus the engine refuses a write from another site to each endpoint with this authenticator
  /// (see `CrossSiteWrites`).
  @override
  bool get readsCookies => true;

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async {
    final id = cookie.read(request);
    if (id == null || !Session.isId(id)) return const Anonymous();
    final hash = Session.hashOf(id);
    return switch (await _liveSession(storeOf?.call(deps) ?? store, hash)) {
      Fail(:final issues) => Refused(issues),
      Pass(value: null) => const Anonymous(),
      Pass(value: (final session, final warnings)) => _resolved(session, hash, deps, warnings: warnings),
    };
  }

  /// Finds the live session of the [hash] in the [store]. If [touchInterval] passed since the last use, writes the
  /// time of the use.
  ///
  /// A failed write does not refuse the request. The result keeps the session, with the issues of the write as
  /// warnings.
  Future<Checked<(Session, Issues?)?>> _liveSession(SessionStore store, SessionHash hash) async {
    final now = clock.now();
    final found = await store.find(hash, now: now);
    final session = found.valueOrNull;
    if (session == null || now.difference(session.touchedAt) < touchInterval) {
      return found.map((found) => found == null ? null : (found, null));
    }
    return Pass((session, (await store.touch(hash, now: now)).issuesOrNull));
  }

  /// Gives the identity of the [session] of the [hash], with the user of [resolve] if there is one.
  ///
  /// The outcome has the [warnings] of the touch, if there are some.
  Future<AuthOutcome> _resolved(Session session, SessionHash hash, D deps, {Issues? warnings}) async {
    final resolve = this.resolve;
    if (resolve == null) return Authenticated(_identityOf(session, hash, user: null), warnings: warnings);
    return switch (await resolve(session.subject, deps)) {
      Fail(:final issues) => Refused(issues),
      Pass(value: null) => Refused(Issues.single(const IdentityUnresolvable())),
      Pass(:final value) => Authenticated(_identityOf(session, hash, user: value), warnings: warnings),
    };
  }

  /// Gives the identity of the [session] of the [hash], with its [user].
  Identity _identityOf(Session session, String hash, {required Object? user}) => Identity(
    subject: session.subject,
    issuer: issuer,
    kind: .user,
    scopes: scopes(session),
    authenticatedAt: session.createdAt,
    claims: {'sessionHash': hash, 'sessionData': session.data},
    user: user,
  );

  @override
  String toString() => 'SessionAuthenticator(${cookie.fullName})';
}

/// The session of an identity that `SessionAuthenticator` made.
extension SessionIdentity on Identity {
  /// The hash of the id of the session, or `null` if the identity does not come from a session.
  SessionHash? get sessionHash => switch (claims['sessionHash']) {
    final String hash => SessionHash(hash),
    _ => null,
  };

  /// The data of the session. The map is empty if the identity does not come from a session.
  Map<String, Object?> get sessionData => switch (claims['sessionData']) {
    final Map<String, Object?> data => data,
    _ => const {},
  };
}
