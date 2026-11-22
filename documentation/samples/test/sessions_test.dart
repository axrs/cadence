import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/sessions.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the portal builds', () {
    expect(buildPortal(InMemorySessionStore()), isA<Pass<Object?>>());
  });

  // #docregion test
  final clock = MkClock(DateTime.utc(2026, 12, 13, 9));
  final sessions = Sessions(store: InMemorySessionStore(), clock: clock);
  final app = MkApp<PortalDeps>(
    routes: portalRoutes,
    dependencies: (sessions: sessions),
    authenticator: sessions.authenticator(),
    work: const UnitOfWork.none(reason: 'the sessions are in memory'),
    clock: clock,
    security: portalSecurity,
  );

  Future<String> signIn() async {
    final res = await app.send(MkRequest.post('/sign-in', data: {'user': 'ana', 'password': 'correct horse'}));
    final cookie = res.headers.first('set-cookie')!;
    return cookie.substring('__Host-session='.length, cookie.indexOf(';'));
  }

  MkRequest me(String id) => MkRequest.get('/me').cookie('__Host-session', id);

  test('the cookie of the sign-in authenticates the caller', () async {
    final id = await signIn();
    expect(await app.send(me(id)), hasData('ana (tok_ana)'));
  });

  test('a session ends after 30 minutes with no use', () async {
    final id = await signIn();
    clock.advance(const Duration(minutes: 30));
    expect(await app.send(me(id)), hasIssue(code: 'cadence.authentication_required'));
  });

  test('a sign-out removes the session and the cookie', () async {
    final id = await signIn();
    final res = await app.send(MkRequest.post('/sign-out').cookie('__Host-session', id));
    expect(res, hasHeader('set-cookie', [startsWith('__Host-session=; Path=/; Max-Age=0;')]));
    expect(await app.send(me(id)), hasStatus(401));
  });

  test('a sign-out from a page of another site gets 403', () async {
    final id = await signIn();
    final res = await app.send(
      MkRequest.post('/sign-out').cookie('__Host-session', id).header('origin', 'https://evil.example'),
    );
    expect(res, allOf(hasProblem(status: 403), hasIssue(code: 'cadence.cross_site_request')));
    final admin = MkRequest.post(
      '/sign-out',
    ).cookie('__Host-session', id).header('origin', 'https://admin.portal.example');
    expect(await app.send(admin), hasStatus(204));
  });
  // #enddocregion test

  // #docregion conformance
  runSessionStoreConformance('InMemorySessionStore', () async => InMemorySessionStoreUnderTest());
  // #enddocregion conformance
}
