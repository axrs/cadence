/// The app of the stream tests: `GET /rows` streams rows of about 1 KB each.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';

/// One row of the stream.
final class Row {
  /// Makes the row [id] with the [text].
  const Row(this.id, this.text);

  /// The number of the row.
  final int id;

  /// The text of the row.
  final String text;

  /// The contract of a row.
  static const contract = Contract<Row>(name: 'OutgoingRow', schema: ObjectRule(_read), toData: _toData);

  static Checked<Row> _read(ObjectReader r) {
    final id = r.required('id', const Integer(min: 0));
    final text = r.required('text', const TextRule());
    return r.build(() => Row(id.value, text.value));
  }

  static Map<String, Object?> _toData(Row row) => {'id': row.id, 'text': row.text};

  /// `GET /rows`: a stream of rows.
  static const endpoint = Endpoint.get(
    '/rows',
    name: 'StreamRows',
    incoming: RequestContract(name: 'IncomingNothing', read: _nothing),
    authentication: .none,
    responses: {200: ResponseSpec.stream(contract)},
  );
}

Checked<String> _nothing(RequestReader r) => r.build(() => '');

/// Gives [count] rows of about 1 KB each, and counts the rows that it made in [made].
final class RowSource {
  /// Makes a source of [count] rows.
  RowSource(this.count);

  /// The number of rows to give.
  final int count;

  /// The number of rows that the source made.
  var made = 0;

  static final _text = 'x' * 1000;

  /// Gives the rows, one at a time.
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

/// Serves [source] on a free port, with the work [unit]. The caller closes the server.
Future<CadenceShelfServer> serveRows(RowSource source, FakeUnitOfWork<String> unit) async => (await startShelf(
  () async => App.build<String, String>(
    routes: [Route.of(Row.endpoint, (_) => _Handler(source))],
    root: 'root',
    work: unit,
    observability: Observability(logs: LogPolicy.json(write: StringBuffer().writeln)),
  ),
  port: 0,
  out: StringBuffer(),
)).valueOrNull!;
