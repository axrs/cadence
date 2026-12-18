import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cookbook_bff/app.dart';
import 'package:cookbook_bff/fake_notes_api.dart';
import 'package:cookbook_bff/http_notes_api.dart';
import 'package:cookbook_bff/notes_api.dart';
import 'package:test/test.dart';

/// An answer of the BFF: the status, the headers and the body as text.
typedef Answer = ({int status, HttpHeaders headers, String body});

/// The code of the first issue of the problem document in the [answer].
String? codeOf(Answer answer) => switch (jsonDecode(answer.body)) {
  {'issues': [{'code': final String code}, ...]} => code,
  _ => null,
};

void main() {
  late FakeNotesApiServer upstream;
  late HttpNotesApi client;
  late Uri bff;

  setUp(() async {
    upstream = await FakeNotesApiServer.start();
    addTearDown(upstream.close);
    client = HttpNotesApi(upstream.url);
    addTearDown(client.close);
    final free = await ServerSocket.bind('localhost', 0);
    final port = free.port;
    await free.close();
    final root = BffRoot(
      sessions: Sessions(store: InMemorySessionStore()),
      notes: Notes(client),
      frontEnd: DirectorySource('public'),
    );
    final server = (await startShelf(
      () async => buildBff(root, security: const SecurityPolicy.strict(environment: .local)),
      port: port,
      out: StringBuffer(),
    )).valueOrNull!;
    addTearDown(server.stop);
    bff = Uri.parse('http://localhost:$port');
  });

  /// Sends a request to the BFF with `dart:io`, as a browser does.
  Future<Answer> send(String method, String path, {String? cookie, Object? json, Map<String, String>? headers}) async {
    final http = HttpClient();
    try {
      final request = await http.openUrl(method, bff.resolve(path));
      if (cookie != null) request.headers.set('cookie', '__Host-session=$cookie');
      headers?.forEach(request.headers.set);
      if (json != null) {
        request.headers.contentType = .json;
        request.write(jsonEncode(json));
      }
      final response = await request.close();
      return (status: response.statusCode, headers: response.headers, body: await utf8.decodeStream(response));
    } finally {
      http.close();
    }
  }

  /// Signs in, and gives the id of the session in the cookie.
  Future<String> signIn({String? old}) async {
    final answer = await send('POST', '/api/sign-in', cookie: old, json: {'user': 'ana', 'password': 'correct horse'});
    expect(answer.status, 204);
    final cookie = answer.headers.value('set-cookie')!;
    expect(cookie, allOf(startsWith('__Host-session='), contains('HttpOnly'), contains('Secure')));
    return cookie.substring('__Host-session='.length, cookie.indexOf(';'));
  }

  // #docregion flow
  test('a browser signs in, reads and adds notes through the notes API, and signs out', () async {
    final id = await signIn();
    expect(upstream.calls.single.path, '/tokens');

    final same = {'sec-fetch-site': 'same-origin', 'origin': bff.origin};
    expect((await send('POST', '/api/notes', cookie: id, json: {'text': 'Buy milk'}, headers: same)).status, 204);
    final read = await send('GET', '/api/notes', cookie: id);
    expect(read.status, 200);
    expect(jsonDecode(read.body), ['Buy milk']);
    expect(read.headers.value('cache-control'), 'no-store');
    // The notes API gets the token of the session and the trace of the request, never the cookie.
    final call = upstream.calls.last;
    expect(call.headers, allOf(containsPair('authorization', 'Bearer tok_ana'), contains('traceparent')));
    expect(call.headers, isNot(contains('cookie')));

    final out = await send('POST', '/api/sign-out', cookie: id);
    expect(out.headers.value('set-cookie'), startsWith('__Host-session=; Path=/; Max-Age=0;'));
    expect((await send('GET', '/api/notes', cookie: id)).status, 401);
  });

  test('a write from a page of another site gets 403, and the notes API gets no call', () async {
    final id = await signIn();
    final calls = upstream.calls.length;
    final write = await send(
      'POST',
      '/api/notes',
      cookie: id,
      json: {'text': 'Send money'},
      headers: {'sec-fetch-site': 'cross-site', 'origin': 'https://evil.example'},
    );
    expect((write.status, codeOf(write)), (403, 'cadence.cross_site_request'));
    expect(upstream.calls, hasLength(calls));
  });

  test('a 503 of the notes API is a 503 of the BFF, with Retry-After', () async {
    final id = await signIn();
    upstream.failWith = 503;
    final read = await send('GET', '/api/notes', cookie: id);
    expect((read.status, read.headers.value('retry-after')), (503, '5'));
  });

  test('the front end: index.html for each page of the app, and a hashed asset for a year', () async {
    final page = await send('GET', '/notes/nte_1');
    expect(page.status, 200);
    expect(page.body, contains('<main id="notes">'));
    expect(page.headers.value('content-security-policy'), contains("connect-src 'self'"));
    final asset = await send('GET', '/app.3f9a1c2b.js');
    expect((asset.status, asset.headers.value('cache-control')), (200, StaticFiles.immutable));
    expect((await send('GET', '/missing.js')).status, 404);
  });
  // #enddocregion flow

  test('a body of the notes API that is not a list of texts is a 502', () async {
    final id = await signIn();
    for (final body in ['{"notes":[]}', '[1]', 'not JSON']) {
      upstream.listBody = body;
      final read = await send('GET', '/api/notes', cookie: id);
      expect((read.status, codeOf(read)), (502, 'cadence.upstream_failed'), reason: body);
    }
  });

  test('a new sign-in replaces the old session, and a wrong password gets 401', () async {
    final old = await signIn();
    final id = await signIn(old: old);
    expect(id, isNot(old));
    expect((await send('GET', '/api/notes', cookie: old)).status, 401);
    final wrong = await send('POST', '/api/sign-in', json: {'user': 'ana', 'password': 'nope'});
    expect((wrong.status, codeOf(wrong)), (401, 'cadence.authentication_invalid'));
  });
}
