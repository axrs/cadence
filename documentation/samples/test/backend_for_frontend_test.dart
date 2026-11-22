import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/backend_for_frontend.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion fake
/// A fake of the notes API in the process: no network. It keeps the headers of each call.
final class FakeNotesApi implements NotesApi {
  /// The notes of each token.
  final stored = <String, List<String>>{'tok_ana': []};

  /// The headers of each call, in sequence.
  final calls = <Map<String, String>>[];

  /// The status of the next calls, for example `503`. `null` answers normally.
  int? failWith;

  @override
  Future<NotesAnswer> token(String user, String password, Map<String, String> headers) async {
    calls.add(headers);
    if (password != 'correct horse') return (status: 401, retryAfter: null, body: '');
    return (status: 200, retryAfter: null, body: 'tok_$user');
  }

  @override
  Future<NotesAnswer> notes(Map<String, String> headers) async {
    calls.add(headers);
    if (failWith case final status?) return (status: status, retryAfter: '5', body: '');
    return (status: 200, retryAfter: null, body: jsonEncode(stored[_token(headers)]));
  }

  @override
  Future<NotesAnswer> addNote(String text, Map<String, String> headers) async {
    calls.add(headers);
    stored[_token(headers)]!.add(text);
    return (status: 201, retryAfter: null, body: '');
  }

  String _token(Map<String, String> headers) => headers['authorization']!.substring('Bearer '.length);
}
// #enddocregion fake

void main() {
  test('the backend builds', () {
    final built = buildBff(store: InMemorySessionStore(), api: FakeNotesApi(), frontEnd: frontEndFiles);
    expect(built, isA<Pass<Object?>>());
  });

  // #docregion test
  late FakeNotesApi api;
  late MkApp<BffDeps> app;

  setUp(() {
    api = FakeNotesApi();
    final sessions = Sessions(store: InMemorySessionStore());
    app = MkApp(
      routes: bffRoutes(frontEndFiles),
      dependencies: (sessions: sessions, notes: Notes(api)),
      authenticator: sessions.authenticator(),
      work: const UnitOfWork.none(reason: 'the sessions are in memory, and the notes API is a fake'),
    );
  });

  Future<String> signIn({String? old}) async {
    var request = MkRequest.post('/api/sign-in', data: {'user': 'ana', 'password': 'correct horse'});
    if (old != null) request = request.cookie('__Host-session', old);
    final cookie = (await app.send(request)).headers.first('set-cookie')!;
    return cookie.substring('__Host-session='.length, cookie.indexOf(';'));
  }

  MkRequest notes(String id) => MkRequest.get('/api/notes').cookie('__Host-session', id);

  test('a read sends the token of the session and the trace to the notes API', () async {
    final id = await signIn();
    final res = await app.send(notes(id));
    expect(res, allOf(hasStatus(200), hasHeader('cache-control', ['no-store'])));
    expect(api.calls.last, allOf(containsPair('authorization', 'Bearer tok_ana'), contains('traceparent')));
    expect(res.headers.first('set-cookie'), isNull);
  });

  test('a new sign-in replaces the old session', () async {
    final old = await signIn();
    final id = await signIn(old: old);
    expect(id, isNot(old));
    expect(await app.send(notes(old)), hasStatus(401));
    expect(await app.send(notes(id)), hasStatus(200));
  });

  test('a write from a page of another site gets 403, and the notes API gets no call', () async {
    final id = await signIn();
    final calls = api.calls.length;
    final write = MkRequest.post('/api/notes', data: {'text': 'Buy milk'}).cookie('__Host-session', id);
    expect(await app.send(write.header('sec-fetch-site', 'cross-site')), hasIssue(code: 'cadence.cross_site_request'));
    expect(api.calls, hasLength(calls));
    expect(await app.send(write.header('sec-fetch-site', 'same-origin')), hasStatus(204));
  });

  test('a 503 of the notes API is a 503 of the backend, with Retry-After', () async {
    final id = await signIn();
    api.failWith = 503;
    final res = await app.send(notes(id));
    expect(res, allOf(hasStatus(503), hasHeader('retry-after', ['5'])));
  });

  test('a page of the front end gets index.html with its Content-Security-Policy', () async {
    final page = await app.send(MkRequest.get('/notes/nte_1'));
    expect(utf8.decode(page.bytes), contains('<script'));
    expect(page.headers['content-security-policy'], contains("connect-src 'self'"));
  });
  // #enddocregion test

  test('a sign-out ends the session, and a wrong password gets 401', () async {
    final id = await signIn();
    final out = await app.send(MkRequest.post('/api/sign-out').cookie('__Host-session', id));
    expect(out, hasHeader('set-cookie', [startsWith('__Host-session=; Path=/; Max-Age=0;')]));
    expect(await app.send(notes(id)), hasStatus(401));
    final wrong = await app.send(MkRequest.post('/api/sign-in', data: {'user': 'ana', 'password': 'nope'}));
    expect(wrong, hasIssue(code: 'cadence.authentication_invalid'));
  });
}
