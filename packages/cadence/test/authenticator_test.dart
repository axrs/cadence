import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const incoming = RequestContract<String>(name: 'Incoming', read: readNothing);

Endpoint<String> endpoint(String name, String path, Authentication authentication) => Endpoint<String>(
  name: name,
  method: HttpMethod.get,
  path: path,
  incoming: incoming,
  authentication: authentication,
  responses: const {},
);

/// An authenticator that gives each request the identity of [subject].
final class FakeAuthenticator implements Authenticator<String> {
  const FakeAuthenticator(this.subject);

  final String subject;

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String dependencies) async =>
      Authenticated(Identity(subject: subject, issuer: dependencies, kind: CredentialKind.user));
}

final request = RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/products'),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: 'req_1', source: 'test'),
);

final class Customer {
  const Customer(this.name);

  final String name;
}

void main() {
  group('Identity', () {
    const identity = Identity(
      subject: 'usr_1',
      issuer: 'https://auth.example',
      kind: CredentialKind.user,
      scopes: {'products:read'},
      claims: {'email': 'a@example.com'},
      user: Customer('Ada'),
    );

    test('userAs gives the user as its type', () {
      expect(identity.userAs<Customer>().valueOrNull?.name, 'Ada');
      expect(identity.userAs<Object>().valueOrNull, isA<Customer>());
    });

    test('userAs with no user gives IdentityUnresolvable', () {
      const anonymousUser = Identity(subject: 'usr_2', issuer: 'x', kind: CredentialKind.machine);
      final issue = anonymousUser.userAs<Customer>().issuesOrNull!.single;
      expect((issue.code, issue.status), ('cadence.identity_unresolvable', 403));
    });

    test('userAs with a user of another type gives an internal issue', () {
      final issue = identity.userAs<String>().issuesOrNull!.single;
      expect((issue.code, issue.status), ('cadence.unexpected', 500));
      expect(((issue.kind as Unexpected).error as StateError).message, contains('is a Customer, not a String'));
    });

    test('toString does not show the claims', () {
      expect(identity.toString(), 'Identity(usr_1, user, https://auth.example)');
    });
  });

  group('authenticators', () {
    test('NoAuthenticator makes each request anonymous', () async {
      expect(await const NoAuthenticator<String>().authenticate(request, 'deps'), isA<Anonymous>());
    });

    test('an authenticator gets the request and the dependencies', () async {
      final outcome = await const FakeAuthenticator('usr_1').authenticate(request, 'issuer-from-deps');
      expect((outcome as Authenticated).identity.issuer, 'issuer-from-deps');
    });

    test('Refused keeps its issues', () {
      final refused = Refused(Issues.single(const AuthenticationInvalid('expired')));
      expect(refused.issues.single.status, 401);
    });
  });

  group('App.build', () {
    final open = Route<Object?, String>.of(
      endpoint('ListProducts', '/products', Authentication.none),
      (d) => FakeHandler(d),
    );
    final optional = Route<Object?, String>.of(
      endpoint('Search', '/search', Authentication.optional),
      (d) => FakeHandler(d),
    );
    final protected = Route<Object?, String>.of(
      endpoint('GetOrder', '/orders/:id', Authentication.required),
      (d) => FakeHandler(d),
    );

    test('the default authenticator is NoAuthenticator, and open routes need nothing more', () {
      final app = App.build<String, String>(routes: [open, optional], root: 'root').valueOrNull!;
      expect(app.authenticator, isA<NoAuthenticator<String>>());
    });

    test('a route that requires authentication with NoAuthenticator fails the build, for each route', () {
      final other = Route<Object?, String>.of(
        endpoint('GetCart', '/cart', Authentication.required),
        (d) => FakeHandler(d),
      );
      final result = App.build<String, String>(routes: [open, protected, other], root: 'root');
      expect(
        [
          for (final issue in result.issuesOrNull!.errors)
            '${issue.code} ${issue.at.pointer} ${(issue.hint! as Because).reason.split(',').first}',
        ],
        [
          'cadence.authentication_required /routes/GetOrder GetOrder: the route requires authentication',
          'cadence.authentication_required /routes/GetCart GetCart: the route requires authentication',
        ],
      );
    });

    test('an authenticator of the app makes the build pass', () {
      final app = App.build<String, String>(
        routes: [open, protected],
        root: 'root',
        authenticator: const FakeAuthenticator('usr_1'),
      ).valueOrNull!;
      expect(app.authenticator, isA<FakeAuthenticator>());
    });

    test('an authenticator of the route makes the build pass, also with NoAuthenticator for the app', () {
      final webhook = Route<Object?, String>.of(
        endpoint('StripeWebhook', '/webhooks/stripe', Authentication.required),
        (d) => FakeHandler(d),
        authenticator: const FakeAuthenticator('webhook:stripe'),
      );
      expect(App.build<String, String>(routes: [webhook], root: 'root').valueOrNull, isNotNull);
      expect(webhook.authenticator, isA<FakeAuthenticator>());
    });

    test('a NoAuthenticator on the route fails the build, also with an authenticator for the app', () {
      final result = App.build<String, String>(
        routes: [Route.of(protected.endpoint, protected.create, authenticator: const NoAuthenticator<String>())],
        root: 'root',
        authenticator: const FakeAuthenticator('usr_1'),
      );
      expect(result.issuesOrNull!.errors.single.code, 'cadence.authentication_required');
    });
  });
}
