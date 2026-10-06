import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A login. The email is optional, so a request with only the sensitive fields reaches the handler.
final class Login {
  const Login(this.password, this.cardToken);

  final String password;
  final String? cardToken;

  static const rule = ObjectRule(_read);

  static Checked<Login> _read(ObjectReader r) {
    r.optional('email', const TextRule());
    final password = r.required('password', const SensitiveField(TextRule(minLength: 1)));
    final card = r.optional('card', const ObjectRule(_readCard));
    return r.build(() => Login(password(), card()));
  }

  static Checked<String> _readCard(ObjectReader r) {
    final token = r.required('token', const SensitiveField(TextRule(minLength: 1)));
    return r.build(() => token());
  }
}

Checked<Login> _login(RequestReader r) {
  final body = r.body(Login.rule);
  return r.build(() => body());
}

Checked<String> _nothing(RequestReader r) => r.build(() => '');

const login = Endpoint<Login>(
  name: 'Login',
  method: HttpMethod.post,
  path: '/sessions',
  incoming: RequestContract<Login>(name: 'IncomingLogin', read: _login, body: BodyRule.required),
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'a login'),
  responses: {204: ResponseSpec.empty()},
);

const profile = Endpoint<String>(
  name: 'GetProfile',
  method: HttpMethod.get,
  path: '/profiles/:id',
  incoming: RequestContract<String>(name: 'IncomingProfile', read: _nothing),
  authentication: Authentication.required,
  responses: {204: ResponseSpec.empty()},
);

final class _LoginHandler extends ActionHandler<Login> {
  const _LoginHandler({this.leak = false});

  final bool leak;

  @override
  Future<Reply> handle(Login incoming, RequestContext ctx) async {
    if (leak) ctx.note('login', '${incoming.password} ${incoming.cardToken}');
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
  dependencies: 'deps',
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

  test('the canaries reach the sensitive fields at each depth of the body', () async {
    final app = appWith(const _Quiet(), leakLogin: true);
    await expectLater(
      expectRedacted(app),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          allOf(contains('${redactionCanary}body.password'), contains('${redactionCanary}body.card.token')),
        ),
      ),
    );
    expect(app.sent, isEmpty, reason: 'expectRedacted does not add to MkApp.sent');
  });
}
