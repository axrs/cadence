import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A user of the app, with an `id`.
final class Staff {
  const Staff(this.id);
  final String id;
}

/// Adds the subject of the caller to the log, or `anonymous`, and gives a 204.
final class WhoAmIHandler extends ActionHandler<Object?> {
  WhoAmIHandler(this.log);
  final List<String> log;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    log.add(ctx.identity?.subject ?? 'anonymous');
    return const Reply.noContent();
  }
}

Checked<Object?> readNothing(RequestReader r) => r.build(() => null);

/// `GET /me`, with optional authentication. The dependencies are the log.
const whoAmIRoute = Route<Object?, List<String>>.of(
  Endpoint<Object?>(
    name: 'WhoAmI',
    method: HttpMethod.get,
    path: '/me',
    incoming: RequestContract<Object?>(name: 'IncomingWhoAmI', read: readNothing),
    authentication: Authentication.optional,
    responses: {204: ResponseSpec.empty()},
  ),
  WhoAmIHandler.new,
);

MkApp<List<String>> appWith(MkAuthenticator<List<String>> authenticator, List<String> log) =>
    MkApp(routes: [whoAmIRoute], dependencies: log, authenticator: authenticator);

void main() {
  test('anonymous makes each caller anonymous', () async {
    final log = <String>[];
    final app = appWith(MkAuthenticator.anonymous(), log);
    expect(await app.send(MkRequest.get('/me')), hasStatus(204));
    expect(log, ['anonymous']);
  });

  test('as gives the user, and the subject is the id of the user', () async {
    final log = <String>[];
    final auth = MkAuthenticator<List<String>>.as(const Staff('stf_1'));
    expect(await appWith(auth, log).send(MkRequest.get('/me')), hasStatus(204));
    expect(log, ['stf_1']);
    final outcome = await auth.authenticate(MkRequest.get('/me').toRaw().valueOrNull!, log);
    final identity = (outcome as Authenticated).identity;
    expect(identity.userAs<Staff>().valueOrNull?.id, 'stf_1');
    expect((identity.issuer, identity.kind), ('mk', CredentialKind.user));
  });

  test('as uses the subject, the scopes and the kind that the test gives', () async {
    final auth = MkAuthenticator<Object?>.as('ada', scopes: {'products:write'}, kind: CredentialKind.machine);
    final outcome = await auth.authenticate(MkRequest.get('/').toRaw().valueOrNull!, null);
    final identity = (outcome as Authenticated).identity;
    expect(identity.subject, 'ada');
    expect(identity.scopes, {'products:write'});
    expect(identity.kind, CredentialKind.machine);
    final named = MkAuthenticator<Object?>.as(const Staff('stf_1'), subject: 'sub_9');
    expect(
      ((await named.authenticate(MkRequest.get('/').toRaw().valueOrNull!, null)) as Authenticated).identity.subject,
      'sub_9',
    );
  });

  test('refusing gives 401 by default, and the status of the kind that the test gives', () async {
    final log = <String>[];
    final refused = await appWith(MkAuthenticator.refusing(), log).send(MkRequest.get('/me'));
    expect(refused, hasStatus(401));
    expect(refused, hasIssue(code: 'cadence.authentication_invalid'));
    final forbidden = await appWith(
      MkAuthenticator.refusing(const IdentityUnresolvable()),
      log,
    ).send(MkRequest.get('/me'));
    expect(forbidden, hasStatus(403));
    expect(log, isEmpty);
  });

  test('next gives an outcome to the requests that match, and the others get the default', () async {
    final log = <String>[];
    final auth = MkAuthenticator<List<String>>.anonymous()
      ..next(
        const MkReply.value(Authenticated(Identity(subject: 'ops', issuer: 'test', kind: CredentialKind.user))),
        condition: predicate<RawRequest>((request) => request.headers.contains('x-staff'), 'has x-staff'),
      );
    final app = appWith(auth, log);
    await app.send(MkRequest.get('/me'));
    await app.send(MkRequest.get('/me').header('x-staff', 'yes'));
    await app.send(MkRequest.get('/me').header('x-staff', 'yes'));
    expect(log, ['anonymous', 'ops', 'anonymous']);
    expect(auth.mk, allAnswersUsed);
    expect(auth.mk.takeAll().valueOrNull, hasLength(3));
  });
}
