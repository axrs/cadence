import 'dart:convert';
import 'dart:io';

import 'package:cookbook_upload_with_ticket/app.dart';
import 'package:test/test.dart';

/// Sends a request with `dart:io`, and gives the status and the JSON body.
Future<(int, Object?)> send(
  String method,
  Uri url, {
  Object? json,
  List<int>? bytes,
  Map<String, String>? headers,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, url);
    headers?.forEach(request.headers.set);
    if (json != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(json));
    }
    if (bytes != null) request.add(bytes);
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
  } finally {
    client.close();
  }
}

void main() {
  // #docregion flow
  test('a client gets a ticket, sends the bytes, completes the upload, and attaches it', () async {
    final folder = Directory.systemTemp.createTempSync('receipts_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final free = await ServerSocket.bind('localhost', 0);
    final port = free.port;
    await free.close();
    final server = (await startLocal(
      directory: '${folder.path}/uploads',
      secret: List.filled(32, 7),
      port: port,
      out: StringBuffer(),
    )).valueOrNull!;
    addTearDown(server.stop);

    final api = Uri.parse('http://localhost:$port');
    const ana = {'authorization': 'Bearer local-ana'};
    final pdf = utf8.encode('%PDF-1.7 a receipt');

    final (created, ticket as Map) = await send(
      'POST',
      api.resolve('/uploads'),
      headers: ana,
      json: {'purpose': 'receipt', 'contentType': 'application/pdf', 'size': pdf.length},
    );
    expect(created, 201);
    final uploadId = ticket['uploadId'] as String;

    final (put, _) = await send(
      ticket['method'] as String,
      Uri.parse(ticket['url'] as String),
      headers: {
        for (final MapEntry(:key, :value) in (ticket['headers'] as Map).entries) key as String: value as String,
      },
      bytes: pdf,
    );
    expect(put, lessThan(300));

    final (_, completed as Map) = await send('POST', api.resolve('/uploads/$uploadId/complete'), headers: ana);
    expect(completed['state'], 'ready');

    final (attached, expense as Map) = await send(
      'POST',
      api.resolve('/expenses/exp_1/receipt'),
      headers: ana,
      json: {'uploadId': uploadId},
    );
    expect((attached, expense['receipt']), (200, uploadId));
  });
  // #enddocregion flow

  test('only the user of the process can open the directory of the uploads', () async {
    final folder = Directory.systemTemp.createTempSync('receipts_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final server = (await startLocal(
      directory: '${folder.path}/uploads',
      secret: List.filled(32, 7),
      port: 0,
      out: StringBuffer(),
    )).valueOrNull!;
    addTearDown(server.stop);
    final mode = FileStat.statSync('${folder.path}/uploads/objects').mode & 0x1ff;
    expect(mode.toRadixString(8), '700');
  }, testOn: 'posix');
}
