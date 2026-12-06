import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<int> _readAmount(RequestReader r) {
  final body = r.body(const ObjectRule(_amount));
  // The contract reads the header, so the description of the request has it. The value is not used.
  r.header('x-client-id', const TextRule());
  return r.build(() => body.value);
}

Checked<int> _amount(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  return f.build(() => amount.value);
}

String _clientId(RequestParts parts) => parts.headers['x-client-id']?.first ?? 'none';

const _byClient = IdempotencyScope.by(_clientId, name: 'client_id');

Route<Object?, String> _route({
  HttpMethod method = HttpMethod.post,
  Idempotency idempotency = const Idempotency.required(),
  Authentication authentication = .required,
  Duration? timeout,
}) => Route<int, String>.of(
  Endpoint<int>(
    name: 'Refund',
    method: method,
    path: '/refund',
    incoming: const RequestContract<int>(name: 'IncomingAmount', read: _readAmount, body: .required),
    authentication: authentication,
    idempotency: idempotency,
    timeouts: Timeouts(request: timeout),
    responses: const {204: ResponseSpec.empty()},
  ),
  (deps) => FakeHandler<int>(deps),
);

/// The issues of a build with the [route].
List<Issue> _issuesOf(
  Route<Object?, String> route, {
  bool store = true,
  bool work = true,
  IdempotencyPolicy policy = const IdempotencyPolicy(),
}) {
  final built = App.build<String, String>(
    routes: [route],
    root: 'root',
    work: work ? FakeUnitOfWork<String>() : const UnitOfWork.none(reason: 'a test'),
    authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    idempotency: IdempotencyKeys(store: store ? (_) => FakeIdempotencyStore() : null, policy: policy),
  );
  return [...?built.issuesOrNull];
}

/// Matches one issue with the [code] and a hint that contains [hint].
Matcher _one(String code, String hint) => allOf(
  hasLength(1),
  everyElement(
    isA<Issue>().having((i) => i.code, 'code', code).having((i) => '${i.hint}', 'hint', contains(hint)),
  ),
);

void main() {
  group('App.build', () {
    test('accepts an endpoint with keys, a store, a work and an authenticated caller', () {
      expect(_issuesOf(_route()), isEmpty);
    });

    for (final method in [HttpMethod.post, HttpMethod.patch]) {
      test('fails for a ${method.value} with Idempotency.none', () {
        expect(
          _issuesOf(_route(method: method, idempotency: .none)),
          _one('cadence.required', 'must declare its idempotency'),
        );
      });
    }

    test('accepts a PUT with Idempotency.none', () {
      expect(_issuesOf(_route(method: HttpMethod.put, idempotency: .none)), isEmpty);
    });

    test('accepts Idempotency.none if requireDeclaration is false', () {
      final issues = _issuesOf(_route(idempotency: .none), policy: const IdempotencyPolicy(requireDeclaration: false));
      expect(issues, isEmpty);
    });

    test('fails for an endpoint with keys and no store', () {
      expect(_issuesOf(_route(), store: false), _one('cadence.required', 'no store'));
    });

    test('fails for an endpoint with keys and no unit of work', () {
      expect(_issuesOf(_route(), work: false), _one('cadence.inconsistent', 'need a unit of work'));
    });

    for (final authentication in [Authentication.none, Authentication.optional]) {
      test('fails for an endpoint with $authentication that scopes by the subject', () {
        expect(
          _issuesOf(_route(authentication: authentication)),
          _one('cadence.inconsistent', 'an anonymous caller has no subject'),
        );
      });

      test('accepts IdempotencyScope.by for an endpoint with $authentication', () {
        final route = _route(
          authentication: authentication,
          idempotency: const Idempotency.required(scope: _byClient),
        );
        expect(_issuesOf(route), isEmpty);
      });
    }

    test('fails if the lease of the policy is not longer than the timeout of the endpoint', () {
      expect(
        _issuesOf(_route(), policy: const IdempotencyPolicy(lease: Duration(seconds: 30))),
        _one('cadence.inconsistent', 'must be longer than the timeout'),
      );
    });

    test('fails if the timeout of the endpoint is not shorter than the lease', () {
      expect(
        _issuesOf(_route(timeout: const Duration(minutes: 2))),
        _one('cadence.inconsistent', 'must be longer than the timeout'),
      );
    });

    test('accepts a timeout shorter than the lease', () {
      expect(_issuesOf(_route(timeout: const Duration(seconds: 5))), isEmpty);
    });
  });

  group('IdempotencyScope.by', () {
    MkApp<String> byClient() => MkApp<String>(
      routes: [
        _route(
          authentication: .none,
          idempotency: const Idempotency.required(scope: _byClient),
        ),
      ],
      deps: 'deps',
    );
    MkRequest request(String client) => MkRequest.post(
      '/refund',
      data: {'amount': 5},
    ).idempotencyKey('8e03978e-40d5-43e8-bc93-6894a57f9324').header('x-client-id', client);

    test('gives another client with the same key a fresh claim', () async {
      final app = byClient();
      await app.send(request('cli_1'));
      expect(await app.send(request('cli_2')), hasStatus(204));
      expect((app.idempotency! as FakeIdempotencyStore).log, hasLength(4));
    });

    test('scopes the key of an anonymous caller by the value of the request', () async {
      final app = byClient();
      await app.send(request('cli_1'));
      const scoped = IdempotencyScopedKey(
        subject: 'cli_1',
        endpoint: 'Refund',
        key: '8e03978e-40d5-43e8-bc93-6894a57f9324',
      );
      expect((app.idempotency! as FakeIdempotencyStore).stored(scoped), isNotNull);
    });
  });
}
