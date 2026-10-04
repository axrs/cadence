@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final class Row {
  const Row(this.id, this.text);

  final int id;
  final String text;

  static const contract = Contract<Row>(name: 'OutgoingRow', schema: ObjectRule(_read), toData: _toData);

  static Checked<Row> _read(ObjectReader r) {
    final id = r.required('id', const Integer(min: 0));
    final text = r.required('text', const TextRule());
    return r.build(() => Row(id(), text()));
  }

  static Object? _toData(Row row) => {'id': row.id, 'text': row.text};
}

const streamRows = Endpoint<String>.get(
  '/rows',
  name: 'StreamRows',
  incoming: RequestContract<String>(name: 'IncomingNothing', read: _nothing),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.stream(Row.contract)},
);

Checked<String> _nothing(RequestReader r) => r.build(() => '');

/// Gives [count] rows of about 1 KB each, and counts the rows that it made in [made].
final class RowSource {
  RowSource(this.count);

  final int count;
  var made = 0;

  static final _text = 'x' * 1000;

  Stream<Checked<Row>> rows() async* {
    for (var i = 0; i < count; i++) {
      made++;
      yield Pass(Row(i, _text));
    }
  }
}

final class _Handler extends ActionHandler<String> {
  const _Handler(this.source);

  final RowSource source;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async =>
      Reply.ok(StreamedPayload(Row.contract, source.rows()));
}

void main() {
  late FakeUnitOfWork<String> unit;
  late ShelfServer server;
  late RowSource source;

  Future<void> serve(int count) async {
    unit = FakeUnitOfWork<String>();
    source = RowSource(count);
    server = (await startShelf(
      () async => App.build<String, String>(
        routes: [Route.of(streamRows, (_) => _Handler(source))],
        root: 'root',
        work: unit,
        observability: Observability(logs: LogPolicy.json(write: (_) {})),
      ),
      port: 0,
      out: StringBuffer(),
    )).valueOrNull!;
    addTearDown(server.close);
  }

  Future<HttpClientResponse> get(HttpClient client) async =>
      (await client.getUrl(server.url.replace(path: '/rows'))).close();

  /// Waits until [done] is true, for at most 5 seconds.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  test('a stream of 100 MB goes out in chunks, in a constant amount of memory, and the work commits', () async {
    await serve(100 * 1000);
    final client = HttpClient();
    addTearDown(client.close);
    final start = ProcessInfo.currentRss;
    var peak = start;
    var bytes = 0;
    final response = await get(client);
    expect(response.headers.value('transfer-encoding'), 'chunked');
    expect(response.headers.contentType?.mimeType, 'application/x-ndjson');
    await for (final chunk in response) {
      bytes += chunk.length;
      if (bytes % (1 << 20) < chunk.length) peak = [peak, ProcessInfo.currentRss].reduce((a, b) => a > b ? a : b);
    }
    expect(bytes, greaterThan(100 * 1000 * 1000));
    // The test and the server run in one process. If the server kept the body in memory, the peak would grow by
    // more than 100 MB.
    expect(peak - start, lessThan(64 << 20), reason: 'the memory grew by ${(peak - start) >> 20} MB');
    await until(() => unit.log.last.startsWith('commit'));
    expect(unit.log.last, startsWith('commit'));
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
