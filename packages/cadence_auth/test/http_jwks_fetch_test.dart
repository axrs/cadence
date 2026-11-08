import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_auth/cadence_auth.dart';
import 'package:test/test.dart';

/// A local server that answers each request with [handle].
Future<HttpServer> serve(FutureOr<void> Function(HttpResponse response) handle) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  // The test server answers each request on its own. The stream does not wait for the answer.
  // ignore: avoid-passing-async-when-sync-expected
  server.listen((request) async {
    await handle(request.response);
    await request.response.close();
  });
  addTearDown(() => server.close(force: true));
  return server;
}

Uri uriOf(HttpServer server) => Uri.parse('http://127.0.0.1:${server.port}/jwks.json');

void main() {
  test('the fetch decodes the JSON and reads the max-age', () async {
    final server = await serve((response) {
      response.headers.set('cache-control', 'public, max-age=600');
      response.write(jsonEncode({'keys': <Object?>[]}));
    });
    final fetched = (await httpJwksFetch()(uriOf(server))).valueOrNull!;
    expect(fetched.document, {'keys': <Object?>[]});
    expect(fetched.maxAge, const Duration(minutes: 10));
  });

  test('a status that is not 200 is upstream_failed with the status', () async {
    final server = await serve((response) => response.statusCode = 503);
    final issue = (await httpJwksFetch()(uriOf(server))).issuesOrNull!.single;
    expect((issue.code, issue.kind.params['upstreamStatus']), ('cadence.upstream_failed', 503));
  });

  test('the fetch does not follow a redirect, and a 3xx status is upstream_failed', () async {
    final keys = await serve((response) => response.write(jsonEncode({'keys': <Object?>[]})));
    final redirect = await serve((response) {
      response.statusCode = 302;
      response.headers.set('location', '${uriOf(keys)}');
    });
    final issue = (await httpJwksFetch()(uriOf(redirect))).issuesOrNull!.single;
    expect((issue.code, issue.kind.params['upstreamStatus']), ('cadence.upstream_failed', 302));
  });

  test('a body that is too large or is not JSON is upstream_failed', () async {
    final large = await serve((response) => response.write('x' * 2048));
    expect((await httpJwksFetch(maxBytes: 1024)(uriOf(large))).issuesOrNull!.single.code, 'cadence.upstream_failed');
    final text = await serve((response) => response.write('not json'));
    expect((await httpJwksFetch()(uriOf(text))).issuesOrNull!.single.code, 'cadence.upstream_failed');
  });

  test('a slow server is upstream_timeout', () async {
    final server = await serve((response) => Future<void>.delayed(const Duration(milliseconds: 300)));
    final fetch = httpJwksFetch(timeout: const Duration(milliseconds: 50));
    expect((await fetch(uriOf(server))).issuesOrNull!.single.code, 'cadence.upstream_timeout');
  });

  test('http is refused for a host that is not a loopback host', () async {
    final checked = await httpJwksFetch()(Uri.parse('http://id.example/jwks.json'));
    expect(checked.issuesOrNull!.single.code, 'cadence.upstream_failed');
  });

  test('maxAgeOf reads max-age, and gives zero for no-store and no-cache', () {
    expect(maxAgeOf(null), isNull);
    expect(maxAgeOf('public'), isNull);
    expect(maxAgeOf('Max-Age=60'), const Duration(minutes: 1));
    expect(maxAgeOf('s-maxage=5, max-age=30'), const Duration(seconds: 30));
    expect(maxAgeOf('no-cache, max-age=60'), Duration.zero);
    expect(maxAgeOf('no-store'), Duration.zero);
    expect(maxAgeOf('max-age=99999999999999999999999'), const Duration(days: 365));
  });
}
