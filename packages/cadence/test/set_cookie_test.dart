import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// `GET /login`, which sets two cookies.
const _login = Endpoint.get(
  '/login',
  name: 'Login',
  incoming: RequestContract(name: 'IncomingLogin', read: _readNothing),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// `GET /cached`, with a public cache policy, which sets a cookie.
const _cached = Endpoint.get(
  '/cached',
  name: 'Cached',
  incoming: RequestContract(name: 'IncomingCached', read: _readNothing),
  authentication: .none,
  cache: CachePolicy.public(maxAge: Duration(minutes: 5)),
  responses: {204: ResponseSpec.empty()},
);

Checked<int> _readNothing(RequestReader r) => r.build(() => 0);

/// Sets the cookie `session` and removes the cookie `theme`.
///
/// If [cache] is not `null`, the reply has it as `Cache-Control`.
final class _LoginHandler extends ActionHandler<int> {
  const _LoginHandler({this.cache});

  final String? cache;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    final session = SetCookie.of('session', 'abc', maxAge: const Duration(hours: 1));
    final theme = SetCookie.expire('theme', prefix: .none);
    return Reply.from(
      Checked.both(session, theme),
      (cookies) => Reply.noContent(
        headers: cache == null ? const Headers.empty() : const Headers.empty().add('cache-control', cache!),
      ).cookie(cookies.$1).cookie(cookies.$2),
    );
  }
}

/// Gives the codes and the pointers of the causes of the one issue of [result].
List<(String, String)> _causes(Checked<SetCookie> result) {
  final issues = (result as Fail<SetCookie>).issues;
  expect(issues.single.code, 'cadence.contract_violation');
  expect(issues.single.status, 500);
  return [for (final cause in issues.single.causes!) (cause.code, cause.at.pointer)];
}

void main() {
  group('SetCookie.of', () {
    test('has the safe defaults', () {
      final cookie = SetCookie.of('session', 'abc').valueOrNull!;
      expect(cookie.name, '__Host-session');
      expect(cookie.header, '__Host-session=abc; Path=/; Secure; HttpOnly; SameSite=Lax');
      expect(cookie.removes, isFalse);
    });

    test('writes each attribute that the app gives', () {
      final cookie = SetCookie.of(
        'theme',
        'dark',
        prefix: .secure,
        path: '/app',
        domain: 'example.com',
        maxAge: const Duration(days: 1),
        httpOnly: false,
        sameSite: .strict,
      ).valueOrNull!;
      expect(
        cookie.header,
        '__Secure-theme=dark; Path=/app; Domain=example.com; Max-Age=86400; Secure; SameSite=Strict',
      );
    });

    test('allows SameSite=None with Secure', () {
      final cookie = SetCookie.of('embed', '1', sameSite: .none).valueOrNull!;
      expect(cookie.header, endsWith('SameSite=None'));
    });

    test('allows an empty value, and a value of base64url', () {
      expect(SetCookie.of('a', ''), isA<Pass<SetCookie>>());
      expect(SetCookie.of('a', 'eyJhIjoxfQ_-'), isA<Pass<SetCookie>>());
    });

    test('does not show the value in the text', () {
      expect('${SetCookie.of('session', 'secret').valueOrNull}', 'SetCookie(__Host-session)');
    });

    test('refuses a name or a value that is not correct, with all issues at one time', () {
      expect(_causes(SetCookie.of('se ssion', 'a;b')), [
        ('cadence.invalid_format', '/name'),
        ('cadence.invalid_format', '/value'),
      ]);
      expect(_causes(SetCookie.of('', 'a b')), [('cadence.required', '/name'), ('cadence.invalid_format', '/value')]);
      expect(_causes(SetCookie.of('a', 'é')), [('cadence.invalid_format', '/value')]);
      expect(_causes(SetCookie.of('a', '"x"')), [('cadence.invalid_format', '/value')]);
    });

    test('refuses a name with a prefix', () {
      expect(_causes(SetCookie.of('__Host-session', 'a')), [('cadence.inconsistent', '/name')]);
      expect(_causes(SetCookie.of('__secure-session', 'a')), [('cadence.inconsistent', '/name')]);
    });

    test('refuses a cookie that is larger than 4096 bytes', () {
      expect(_causes(SetCookie.of('a', 'x' * 4096)), [('cadence.too_large', '/value')]);
      expect(SetCookie.of('a', 'x' * (4096 - '__Host-a'.length)), isA<Pass<SetCookie>>());
    });

    test('refuses a path, a domain or a max age that is not correct', () {
      expect(_causes(SetCookie.of('a', 'b', prefix: .none, path: 'app')), [('cadence.invalid_format', '/path')]);
      expect(_causes(SetCookie.of('a', 'b', prefix: .none, path: '/a;b')), [('cadence.invalid_format', '/path')]);
      expect(_causes(SetCookie.of('a', 'b', prefix: .none, domain: 'a b')), [('cadence.invalid_format', '/domain')]);
      expect(_causes(SetCookie.of('a', 'b', maxAge: const Duration(seconds: -1))), [('cadence.too_small', '/maxAge')]);
    });

    test('refuses attributes that the prefix or SameSite=None does not allow', () {
      expect(_causes(SetCookie.of('a', 'b', path: '/app', domain: 'example.com', secure: false, sameSite: .none)), [
        ('cadence.inconsistent', '/secure'),
        ('cadence.inconsistent', '/path'),
        ('cadence.inconsistent', '/domain'),
        ('cadence.inconsistent', '/sameSite'),
      ]);
      expect(_causes(SetCookie.of('a', 'b', prefix: .secure, secure: false)), [('cadence.inconsistent', '/secure')]);
      expect(SetCookie.of('a', 'b', prefix: .none, secure: false), isA<Pass<SetCookie>>());
    });
  });

  group('SetCookie.expire', () {
    test('removes the cookie with the same name, path and domain', () {
      final cookie = SetCookie.expire('session').valueOrNull!;
      expect(cookie.removes, isTrue);
      expect(
        cookie.header,
        '__Host-session=; Path=/; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Secure; HttpOnly; SameSite=Lax',
      );
    });

    test('has the checks of SetCookie.of', () {
      expect(_causes(SetCookie.expire('se ssion')), [('cadence.invalid_format', '/name')]);
    });
  });

  group('Reply.cookie', () {
    test('adds one Set-Cookie header for each cookie, after the headers of the reply', () {
      final a = SetCookie.of('a', '1').valueOrNull!;
      final b = SetCookie.of('b', '2').valueOrNull!;
      final reply = Reply.ok(Payload.empty, headers: const Headers.empty().add('x-a', '1')).cookie(a).cookie(b);
      expect((reply as Respond).headers.values('set-cookie'), [a.header, b.header]);
      expect(reply.headers['x-a'], '1');
      expect(reply.status, 200);
    });

    test('keeps the status, the payload and the location of a redirect', () {
      final reply = Reply.seeOther(Uri.parse('/home')).cookie(SetCookie.of('a', '1').valueOrNull!) as Respond;
      expect(reply.status, 303);
      expect(reply.headers['location'], '/home');
    });

    test('gives a Reject back with no change', () {
      final reject = Reply.fail(const NotFound('note'));
      expect(reject.cookie(SetCookie.of('a', '1').valueOrNull!), same(reject));
    });

    test('the response has each cookie in its own Set-Cookie header', () async {
      final app = MkApp(routes: [Route.of(_login, (_) => const _LoginHandler())], dependencies: 'deps');
      final res = await app.send(MkRequest.get('/login'));
      expect(res, hasStatus(204));
      expect(
        res,
        hasHeader('set-cookie', [
          '__Host-session=abc; Path=/; Max-Age=3600; Secure; HttpOnly; SameSite=Lax',
          'theme=; Path=/; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Secure; HttpOnly; SameSite=Lax',
        ]),
      );
    });

    test('a response that sets a cookie gets no-store, unless the handler gives Cache-Control', () async {
      final app = MkApp(
        routes: [
          Route.of(_login, (_) => const _LoginHandler()),
          Route.of(_cached, (_) => const _LoginHandler()),
        ],
        dependencies: 'deps',
      );
      expect(await app.send(MkRequest.get('/login')), hasHeader('cache-control', ['no-store']));
      expect(await app.send(MkRequest.get('/cached')), hasHeader('cache-control', ['no-store']));
      final own = MkApp(
        routes: [Route.of(_login, (_) => const _LoginHandler(cache: 'private, max-age=60'))],
        dependencies: 'deps',
      );
      expect(await own.send(MkRequest.get('/login')), hasHeader('cache-control', ['private, max-age=60']));
    });
  });
}
