/// Starts each server script of `bin` in its own process, and tests it over HTTP.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The status, the `Content-Type` and the decoded JSON body of a `GET` to [url].
Future<(int, String?, Object?)> getJson(Uri url, {String? token}) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(url);
    if (token != null) request.headers.set('authorization', 'Bearer $token');
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    return (response.statusCode, response.headers.contentType?.mimeType, jsonDecode(body));
  } finally {
    client.close();
  }
}

/// The status, the `Content-Type` and the text body of a `GET` to [url].
Future<(int, String?, String)> getText(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    return (response.statusCode, response.headers.contentType?.mimeType, await response.transform(utf8.decoder).join());
  } finally {
    client.close();
  }
}

void main() {
  test('bin/server.dart does not start with a bad configuration: it lists each issue and exits with 78', () async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['bin/server.dart'],
      environment: {'PORT': '80a', 'SHOP_LOG_FORMAT': 'xml', 'DATABASE_URL': ''},
    );
    expect(result.exitCode, 78, reason: '${result.stderr}');
    expect(
      '${result.stderr}',
      allOf(
        contains('Issues: 3.'),
        contains('/config/PORT'),
        contains('/config/SHOP_LOG_FORMAT'),
        contains('/config/DATABASE_URL'),
      ),
    );
    expect('${result.stdout}', isNot(contains('Listening on')));
  });

  for (final script in ['bin/server.dart', 'bin/relic_server.dart']) {
    // Under the load of `task check`, the compile and the start of a server can take more than the default 30 s.
    test(
      '$script serves GetProduct, a bad id is a problem, and the admin port has the metrics',
      timeout: const Timeout(Duration(minutes: 2)),
      () async {
        final process = await Process.start(
          Platform.resolvedExecutable,
          [script],
          environment: {'PORT': '0', 'SHOP_ADMIN_PORT': '0'},
        );
        addTearDown(process.kill);
        final lines = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
        final adminLine = lines.firstWhere((line) => line.startsWith('Admin routes on '));
        final listening = await lines
            .firstWhere((line) => line.startsWith('Listening on '))
            .timeout(const Duration(seconds: 60));
        final url = Uri.parse(listening.substring('Listening on '.length));
        final admin = Uri.parse((await adminLine).substring('Admin routes on '.length));

        final (status, type, product) = await getJson(url.resolve('/products/prd_1'));
        expect((status, type), (200, 'application/json'));
        expect(product, allOf(containsPair('id', 'prd_1'), containsPair('name', 'Desk lamp')));

        final (badStatus, badType, problem) = await getJson(url.resolve('/products/lamp'));
        expect((badStatus, badType), (422, 'application/problem+json'));
        expect(((problem! as Map)['issues'] as List).single, containsPair('pointer', '/path/productId'));

        final (docStatus, docType, document) = await getJson(url.resolve('/openapi.json'));
        expect((docStatus, docType), (200, 'application/json'));
        expect((document! as Map)['info'], {'title': 'shop_service', 'version': '1'});
        expect((document as Map)['paths'], contains('/products/{productId}'));

        final (pageStatus, pageType, page) = await getText(url.resolve('/openapi'));
        expect((pageStatus, pageType), (200, 'text/html'));
        expect(page, allOf(contains('data-document="openapi.json"'), contains('src="openapi/viewer.js"')));
        final (scriptStatus, scriptType, _) = await getText(url.resolve('/openapi/viewer.js'));
        expect((scriptStatus, scriptType), (200, 'text/javascript'));

        final (metricsStatus, _, metrics) = await getJson(
          admin.resolve('/_admin/metrics?filter=http.'),
          token: 'local-admin',
        );
        expect(metricsStatus, 200);
        final timers = (metrics! as Map)['timers'] as Map;
        expect(timers.keys, contains(startsWith('http.server.request.duration{method=GET,route=/products/:productId')));
        final (healthStatus, _, _) = await getJson(admin.resolve('/_admin/health'));
        expect(healthStatus, 200);
        final client = HttpClient();
        addTearDown(client.close);
        final onMainPort = await (await client.getUrl(url.resolve('/_admin/metrics'))).close();
        expect(onMainPort.statusCode, 404, reason: 'the main port does not serve the admin routes');
        await onMainPort.drain<void>();
      },
    );
  }
}
