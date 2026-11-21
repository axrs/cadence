import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/cookies.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  final app = MkApp<CookieDeps>(
    routes: cookieRoutes,
    dependencies: (newSessionId: () => 'ses_1'),
    work: const UnitOfWork.none(reason: 'the sessions are not stored'),
  );

  test('a sign-in sets the session cookie with the safe defaults', () async {
    final res = await app.send(MkRequest.post('/sign-in'));
    expect(res, hasStatus(303));
    expect(
      res,
      hasHeader('set-cookie', ['__Host-session=ses_1; Path=/; Max-Age=28800; Secure; HttpOnly; SameSite=Lax']),
    );
  });

  test('a sign-out removes the cookie', () async {
    final res = await app.send(MkRequest.post('/sign-out'));
    expect(res, hasHeader('set-cookie', [startsWith('__Host-session=; Path=/; Max-Age=0;')]));
  });

  test('a name that is not correct gives a Fail, and no exception', () {
    expect(SetCookie.of('my session', 'ses_1'), isA<Fail<SetCookie>>());
  });
}
// #enddocregion test
