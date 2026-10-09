@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The status, the `Content-Type` and the decoded JSON body of a `GET` to [url].
Future<(int, String?, Object?)> getJson(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    final body = await response.transform(utf8.decoder).join();
    return (response.statusCode, response.headers.contentType?.mimeType, jsonDecode(body));
  } finally {
    client.close();
  }
}

void main() {
  test('bin/server.dart serves GetProduct, and a bad id is a problem', () async {
    final process = await Process.start(
      Platform.resolvedExecutable,
      [
        'bin/server.dart',
      ],
      environment: {'PORT': '0'},
    );
    addTearDown(process.kill);
    final lines = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
    final listening = await lines
        .firstWhere((line) => line.startsWith('Listening on '))
        .timeout(const Duration(seconds: 60));
    final url = Uri.parse(listening.substring('Listening on '.length));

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
  });
}
