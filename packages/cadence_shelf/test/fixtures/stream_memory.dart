/// Streams 100 MB from a server to a client in this process, and writes the measurements as one JSON line.
///
/// `stream_test.dart` runs this program in a process of its own. Thus the memory of the other tests is not in the
/// measurement.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_test/cadence_test.dart';

import 'row.dart';

// This file is a program that a test runs, not a test. Thus its name does not end with `_test.dart`.
// ignore: prefer-correct-test-file-name
Future<void> main() async {
  final unit = FakeUnitOfWork<String>();
  final server = await serveRows(RowSource(100 * 1000), unit);
  final client = HttpClient();
  final start = ProcessInfo.currentRss;
  var peak = start;
  var bytes = 0;
  final response = await (await client.getUrl(server.uri.replace(path: '/rows'))).close();
  await for (final chunk in response) {
    bytes += chunk.length;
    if (bytes % (1 << 20) < chunk.length && ProcessInfo.currentRss > peak) peak = ProcessInfo.currentRss;
  }
  // The work commits after the last chunk. Wait for at most 5 seconds.
  for (var i = 0; i < 100 && !(unit.log.lastOrNull?.startsWith('commit') ?? false); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  client.close();
  await server.close();
  stdout.writeln(
    jsonEncode({
      'bytes': bytes,
      'growth': peak - start,
      'transferEncoding': response.headers.value('transfer-encoding'),
      'mimeType': response.headers.contentType?.mimeType,
      'lastWork': unit.log.lastOrNull,
    }),
  );
}
