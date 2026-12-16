import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A login. The email is optional, so a request with only the sensitive fields reaches the handler.
final class Login {
  const Login(this.password, this.cardToken, this.tokens);

  final String password;
  final String? cardToken;
  final Map<String, String>? tokens;

  static const rule = ObjectRule(_read);

  static Checked<Login> _read(ObjectReader r) {
    r.optional('email', const TextRule());
    final password = r.required('password', const SensitiveField(TextRule(minLength: 1)));
    final card = r.optional('card', const ObjectRule(_readCard));
    final tokens = r.optional('tokens', const MapOf(SensitiveField(TextRule(minLength: 1))));
    return r.build(() => Login(password.value, card.value, tokens.value));
  }

  static Checked<String> _readCard(ObjectReader r) {
    final token = r.required('token', const SensitiveField(TextRule(minLength: 1)));
    return r.build(() => token.value);
  }
}

Checked<Login> _login(RequestReader r) {
  final body = r.body(Login.rule);
  return r.build(() => body.value);
}

Checked<String> _nothing(RequestReader r) => r.build(() => '');

const login = Endpoint<Login>(
  name: 'Login',
  method: HttpMethod.post,
  path: '/sessions',
  incoming: RequestContract<Login>(name: 'IncomingLogin', read: _login, body: .required),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a login'),
  responses: {204: ResponseSpec.empty()},
);

const profile = Endpoint<String>(
  name: 'GetProfile',
  method: HttpMethod.get,
  path: '/profiles/:id',
  incoming: RequestContract<String>(name: 'IncomingProfile', read: _nothing),
  authentication: .required,
  responses: {204: ResponseSpec.empty()},
);

final class _LoginHandler extends ActionHandler<Login> {
  const _LoginHandler({this.leak = false});

  final bool leak;

  @override
  Future<Reply> handle(Login incoming, RequestContext ctx) async {
    if (leak) ctx.note('login', '${incoming.password} ${incoming.cardToken} ${incoming.tokens?.values.join(' ')}');
    return const Reply.noContent();
  }
}

/// A handler that writes the raw API key to the trace. It is the leak that the check must find.
final class _Leaky extends ActionHandler<String> {
  const _Leaky();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.note('key', ctx.headers.first('x-api-key'));
    return const Reply.noContent();
  }
}

/// A handler that writes each header with the prefix `x-secret-` to the trace.
final class _LeakyPrefix extends ActionHandler<String> {
  const _LeakyPrefix();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    for (final MapEntry(:key, :value) in ctx.headers.entries) {
      if (key.startsWith('x-secret-') || key == 'x-shop-token') ctx.note(key, value);
    }
    return const Reply.noContent();
  }
}

final class _Quiet extends ActionHandler<String> {
  const _Quiet();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

MkApp<String> appWith(ActionHandler<String> profileHandler, {bool leakLogin = false}) => MkApp<String>(
  routes: [
    Route.of(login, (_) => _LoginHandler(leak: leakLogin)),
    Route.of(profile, (_) => profileHandler),
  ],
  deps: 'deps',
  authenticator: MkAuthenticator.as('sam'),
);

void main() {
  test('the standard redaction keeps each canary out of the logs and the traces', () async {
    await expectRedacted(appWith(const _Quiet()), authenticate: (request) => request.header('x-user', 'sam'));
  });

  test('a handler that writes a header to the trace fails the check, with the route and the canary', () async {
    final app = appWith(const _Leaky());
    await expectLater(
      expectRedacted(app),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          contains('GetProfile: the trace has ${redactionCanary}header-x-api-key'),
        ),
      ),
    );
  });

  test('the check sends a sample name for each matcher, and finds its leak', () async {
    final app = MkApp(
      routes: [Route.of(profile, (_) => const _LeakyPrefix())],
      deps: 'deps',
      authenticator: MkAuthenticator<String>.as('sam'),
      observability: const Observability(
        redaction: Redaction.standard(headerMatchers: [NameMatcher.prefix('x-secret-')]),
      ),
    );
    await expectLater(
      expectRedacted(app),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          contains('GetProfile: the trace has ${redactionCanary}header-x-secret-canary'),
        ),
      ),
    );
  });

  test('the check sends a canary in each extra header of the redaction, and finds its leak', () async {
    final app = MkApp(
      routes: [Route.of(profile, (_) => const _LeakyPrefix())],
      deps: 'deps',
      authenticator: MkAuthenticator<String>.as('sam'),
      observability: const Observability(redaction: Redaction.standard(extraHeaders: {'x-shop-token'})),
    );
    await expectLater(
      expectRedacted(app),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          contains('GetProfile: the trace has ${redactionCanary}header-x-shop-token'),
        ),
      ),
    );
  });

  test(
    'MkApp.of keeps the redaction of the app, so the check finds a redaction that lost the standard names',
    () async {
      // `headers:` replaces the standard names, so `authorization` is not redacted.
      final built = App.build<String, String>(
        routes: [Route.of(profile, (_) => const _Leaky())],
        root: 'deps',
        authenticator: MkAuthenticator<String>.as('sam'),
        observability: const Observability(redaction: Redaction.standard(headers: {'x-shop-token'})),
      ).valueOrNull!;
      final app = MkApp.of(built);
      expect(app.app.observability.redaction.headers, {'x-shop-token'});
      await expectLater(
        expectRedacted(app),
        throwsA(
          isA<TestFailure>().having(
            (failure) => failure.message,
            'message',
            contains('GetProfile: the trace has ${redactionCanary}header-x-api-key'),
          ),
        ),
      );
    },
  );

  test('the canaries reach the sensitive fields at each depth of the body', () async {
    final app = appWith(const _Quiet(), leakLogin: true);
    await expectLater(
      expectRedacted(app),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          allOf(
            contains('${redactionCanary}body.password'),
            contains('${redactionCanary}body.card.token'),
            contains('${redactionCanary}body.tokens.key'),
          ),
        ),
      ),
    );
    expect(app.sent, isEmpty, reason: 'expectRedacted does not add to MkApp.sent');
  });

  test('a unique list gets two equal canaries, and the advice names the rule around the field', () async {
    final app = MkApp(routes: [Route.of(_codes, (_) => const _CodesHandler())], deps: 'deps');
    await expectLater(
      expectRedacted(app),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          allOf(
            contains('SaveCodes: the trace has ${redactionCanary}body.0'),
            contains('find the rule around the field'),
          ),
        ),
      ),
    );
  });
}

/// A unique list of sensitive codes that records the whole list in the issue of a duplicate, as `Many` did before.
final class _LeakyUnique extends Schema<List<Object?>> {
  const _LeakyUnique();

  static const _many = Many(SensitiveField(TextRule()), unique: true);

  @override
  Checked<List<Object?>> check(ParseContext context, Object? data) => switch (data) {
    [final first, final second, ...] when first == second => Fail(
      Issues.of(Issue(const DuplicateItem(0), received: Recorded(data))),
    ),
    _ => _many.parse(data, context: context),
  };

  @override
  SchemaDescription describe() => _many.describe();
}

Checked<List<Object?>> _readCodes(RequestReader r) {
  final body = r.body(const _LeakyUnique());
  return r.build(() => body.value);
}

const _codes = Endpoint<List<Object?>>(
  name: 'SaveCodes',
  method: HttpMethod.post,
  path: '/codes',
  incoming: RequestContract<List<Object?>>(name: 'IncomingCodes', read: _readCodes, body: .required),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

final class _CodesHandler extends ActionHandler<List<Object?>> {
  const _CodesHandler();

  @override
  Future<Reply> handle(List<Object?> incoming, RequestContext ctx) async => const Reply.noContent();
}
