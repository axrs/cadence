@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'fixtures/row.dart';

void main() {
  late FakeUnitOfWork<String> unit;
  late CadenceShelfServer server;
  late RowSource source;

  Future<void> serve(int count) async {
    unit = FakeUnitOfWork<String>();
    source = RowSource(count);
    server = await serveRows(source, unit);
    addTearDown(server.close);
  }

  Future<HttpClientResponse> get(HttpClient client) async =>
      (await client.getUrl(server.uri.replace(path: '/rows'))).close();

  /// Waits until [done] is true, for at most 5 seconds.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  test('a stream of 100 MB goes out in chunks, in a constant amount of memory, and the work commits', () async {
    // Measure in a process of its own. In this process, the memory of the other tests changes the measurement.
    final result = await Process.run(Platform.resolvedExecutable, [
      'test/fixtures/stream_memory.dart',
    ]).timeout(const Duration(seconds: 90));
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final lines = const LineSplitter().convert('${result.stdout}');
    final measured = jsonDecode(lines.lastWhere((line) => line.startsWith('{'))) as Map<String, Object?>;
    expect(measured['transferEncoding'], 'chunked');
    expect(measured['mimeType'], 'application/x-ndjson');
    expect(measured['bytes']! as int, greaterThan(100 * 1000 * 1000));
    // If the server kept the body in memory, the process would grow by more than 100 MB.
    final growth = measured['growth']! as int;
    expect(growth, lessThan(64 << 20), reason: 'the memory grew by ${growth >> 20} MB');
    expect(measured['lastWork'], startsWith('commit'));
  });

  test('a client that does not read stops the stream, and a client that leaves rolls the work back', () async {
    await serve(1000 * 1000);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final response = await get(client);
    final subscription = response.listen(null)..pause();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final made = source.made;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    // The socket buffers some rows, but the server does not make more rows while the client does not read.
    expect(source.made, made);
    expect(made, lessThan(20 * 1000));
    await subscription.cancel();
    client.close(force: true);
    await until(() => unit.log.last.startsWith('rollback'));
    expect(unit.log.last, startsWith('rollback'));
  });
}
