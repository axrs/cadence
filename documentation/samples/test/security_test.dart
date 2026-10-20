import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/guides/security.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  final app = MkApp<NotesDeps>(
    routes: securedRoutes,
    dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
    security: serverSecurity,
  );

  test('each route keeps the secure defaults', () => expectSecureDefaults(app));

  test('each response has the security headers', () async {
    final res = await app.send(MkRequest.get('/notes/nte_1'));
    expect(res, hasHeader('x-content-type-options', ['nosniff']));
    expect(res, hasHeader('content-security-policy', [contains("default-src 'none'")]));
  });

  test('the web app can call the API, and another site cannot', () async {
    final allowed = await app.send(MkRequest.get('/notes/nte_1').header('origin', 'https://admin.notes.example'));
    expect(allowed, hasHeader('access-control-allow-origin', ['https://admin.notes.example']));
    final other = await app.send(MkRequest.get('/notes/nte_1').header('origin', 'https://evil.example'));
    expect(other.headers.first('access-control-allow-origin'), isNull);
  });

  test('a body over the limit of the endpoint gets 413, before the handler runs', () async {
    final res = await app.send(MkRequest.post('/notes', data: {'text': 'x' * 5000}));
    expect(res, hasProblem(status: 413));
  });

  test('a query with more than 20 parameters is refused', () async {
    var request = MkRequest.get('/notes/nte_1');
    for (var i = 0; i < 21; i++) {
      request = request.query('p$i', 'x');
    }
    final res = await app.send(request);
    expect(res, hasIssue(code: 'cadence.too_large', pointer: '/query'));
    expect(res, hasProblem(status: 422));
  });

  test('App.build refuses a policy that is not safe', () {
    final root = (notes: NoteStore({}));
    const any = SecurityPolicy.strict(cors: Cors.allow(origins: {'*'}, credentials: true));
    expect(buildSecuredApp(root, security: any), isA<Fail<Object?>>());
    const relaxed = SecurityPolicy.relaxed(environment: Environment.production);
    expect(buildSecuredApp(root, security: relaxed), isA<Fail<Object?>>());
  });
}
// #enddocregion test
