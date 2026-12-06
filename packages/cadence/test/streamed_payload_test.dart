import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final class Row {
  const Row(this.id, this.note, {this.amount = 1});

  final String id;
  final String note;
  final int amount;

  static const contract = Contract<Row>(name: 'OutgoingRow', schema: ObjectRule(_read), toData: _toData);

  static Checked<Row> _read(ObjectReader r) {
    final id = r.required('id', const TextRule());
    final note = r.required('note', const TextRule());
    final amount = r.required('amount', const Integer(min: 0));
    return r.build(() => Row(id.value, note.value, amount: amount.value));
  }

  static Object? _toData(Row row) => {'id': row.id, 'note': row.note, 'amount': row.amount};
}

final codecs = CodecRegistry([const JsonCodec()], fallback: const JsonCodec());
final encoder = ReplyEncoder(codecs);
final strictEncoder = ReplyEncoder(codecs, strictAccept: true);

Future<(String, String)> encode(Stream<Checked<Row>> items, {String accept = '*/*', bool strict = false}) async {
  final encoded = (strict ? strictEncoder : encoder).encode(
    Reply.ok(StreamedPayload(Row.contract, items)),
    accept: AcceptHeader.parse(accept),
    requestId: 'req_1',
  );
  final body = encoded.response.body;
  final bytes = body.bytes ?? [for (final chunk in await body.stream!.toList()) ...chunk];
  return (body.contentType ?? '', utf8.decode(bytes));
}

Stream<Checked<Row>> rows(List<Checked<Row>> items) => Stream.fromIterable(items);

/// An endpoint that gives a stream of rows at `/rows`, with the [method].
Endpoint<String> stream({HttpMethod method = HttpMethod.get}) => Endpoint<String>(
  name: 'StreamRows',
  method: method,
  path: '/rows',
  incoming: const RequestContract<String>(name: 'IncomingNothing', read: _nothing),
  authentication: .none,
  idempotency: const Idempotency.notApplicable(reason: 'a read'),
  responses: const {200: ResponseSpec.stream(Row.contract)},
);

void main() {
  group('the encoder', () {
    test('NDJSON is the default: one JSON value on each line', () async {
      final (type, text) = await encode(rows([const Pass(Row('r1', 'a')), const Pass(Row('r2', 'b'))]));
      expect(type, 'application/x-ndjson');
      expect(text, '{"id":"r1","note":"a","amount":1}\n{"id":"r2","note":"b","amount":1}\n');
    });

    test('CSV has a header row, quotes a cell with a comma or a quote, and ends each row with CR LF', () async {
      final (type, text) = await encode(
        rows([const Pass(Row('r1', 'a, "b"')), const Pass(Row('r2', 'c', amount: 2))]),
        accept: 'text/csv',
      );
      expect(type, 'text/csv');
      expect(text, 'id,note,amount\r\nr1,"a, ""b""",1\r\nr2,c,2\r\n');
    });

    test('CSV writes a decimal as its text and bytes as base64url, also in a nested map', () {
      final writer = CsvWriter();
      final row = writer.item({
        'price': DataDecimal(BigInt.from(1250), 2),
        'logo': DataBytes([1, 2, 3]),
        'meta': {
          'p': DataDecimal(BigInt.from(15), 1),
          'b': DataBytes([255]),
        },
      });
      expect(utf8.decode(row.valueOrNull!), 'price,logo,meta\r\n12.50,AQID,"{""p"":""1.5"",""b"":""_w==""}"\r\n');
    });

    test('CSV puts a quote mark before a text cell that a spreadsheet reads as a formula', () async {
      final notes = ['=1+1', '+1', '-1', '@SUM(A1)', '\tx', '\rx', 'a=b', ''];
      final (_, text) = await encode(
        rows([for (final (i, note) in notes.indexed) Pass(Row('r$i', note, amount: i))]),
        accept: 'text/csv',
      );
      expect(
        text,
        'id,note,amount\r\n'
        "r0,'=1+1,0\r\n"
        "r1,'+1,1\r\n"
        "r2,'-1,2\r\n"
        "r3,'@SUM(A1),3\r\n"
        "r4,'\tx,4\r\n"
        'r5,"\'\rx",5\r\n'
        'r6,a=b,6\r\n'
        'r7,,7\r\n',
      );
    });

    test('CSV also guards the header row and the full-width formula characters', () {
      final writer = CsvWriter();
      final first = writer.item({'=HYPERLINK("x")': 1, 'name': '\uFF1D1+1'});
      final second = writer.item({'=HYPERLINK("x")': 2, 'name': '\uFF20x'});
      expect(utf8.decode(first.valueOrNull!), '"\'=HYPERLINK(""x"")",name\r\n1,\'\uFF1D1+1\r\n');
      expect(utf8.decode(second.valueOrNull!), "2,'\uFF20x\r\n");
    });

    test('a Fail item ends the stream with one problem item', () async {
      final (_, ndjson) = await encode(
        rows([
          const Pass(Row('r1', 'a')),
          Fail(Issues.single(const NotFound('row', id: 'r2'))),
          const Pass(Row('r3', 'c')),
        ]),
      );
      final lines = const LineSplitter().convert(ndjson);
      expect(lines, hasLength(2));
      final problem = (jsonDecode(lines.last) as Map<String, Object?>)[r'$problem']! as Map<String, Object?>;
      expect(problem['status'], 404);
      expect(problem['requestId'], 'req_1');
      final (_, csv) = await encode(rows([Fail(Issues.single(const NotFound('row', id: 'r1')))]), accept: 'text/csv');
      expect(csv, '#error,cadence.not_found,req_1\r\n');
    });

    test('an item that breaks its contract, or an error of the stream, is a problem with no internal detail', () async {
      final (_, broken) = await encode(rows([const Pass(Row('r1', 'a', amount: -1))]));
      expect(broken, contains('"status":500'));
      expect(broken, isNot(contains('amount')));
      final (_, thrown) = await encode(Stream.error(StateError('the cursor closed')));
      expect(thrown, contains('"status":500'));
      expect(thrown, isNot(contains('cursor')));
    });

    test('with strictAccept, an Accept that agrees with no form is a 406', () async {
      final encoded = strictEncoder.encode(
        Reply.ok(StreamedPayload.values(Row.contract, const Stream<Row>.empty())),
        accept: AcceptHeader.parse('image/png'),
      );
      expect(encoded.response.status, 406);
    });
  });

  group('the engine', () {
    group('a stream that the client reads', () {
      Future<(MkResponse, FakeUnitOfWork<String>)> read() async {
        final unit = FakeUnitOfWork<String>();
        Stream<Checked<Row>> items() async* {
          for (final id in ['r1', 'r2']) {
            unit.log.add('read $id in ${unit.works.single.state.name}');
            yield Pass(Row(id, 'x'));
          }
        }

        final app = MkApp<String>(routes: [Route.of(stream(), (_) => _Handler(items))], deps: 'deps', work: unit);
        return (await app.send(MkRequest.get('/rows')), unit);
      }

      test('gives each item', () async {
        final (res, _) = await read();
        expect(res, hasStatus(200));
        expect(const LineSplitter().convert(utf8.decode(res.bytes)), hasLength(2));
      });

      test('keeps the work open while the client reads the stream', () async {
        final (_, unit) = await read();
        expect(unit.log.first, startsWith('begin'));
        expect(unit.log.sublist(1, 3), ['read r1 in open', 'read r2 in open']);
      });

      test('commits the work at the end of the stream', () async {
        final (_, unit) = await read();
        expect(unit.log.last, startsWith('commit'));
        expect(unit.verify(), isPass());
      });
    });

    for (final (label, interceptor) in [
      ('a replaced body', _ReplaceBody()),
      ('an unsafe header', _UnsafeHeader()),
    ]) {
      test('rolls back the work if no client reads the stream, because of $label', () async {
        final unit = FakeUnitOfWork<String>();
        final app = MkApp<String>(
          routes: [Route.of(stream(), (_) => _Handler(() => Stream.value(const Pass(Row('r1', 'x')))))],
          deps: 'deps',
          work: unit,
          interceptors: [interceptor],
          strict: false,
        );

        await app.send(MkRequest.get('/rows'));

        expect(unit.log.last, startsWith('rollback'));
        expect(unit.works.single.state.name, isNot('open'));
      });
    }

    group('with strictAccept', () {
      MkApp<String> strict() => MkApp<String>(
        routes: [Route.of(stream(), (_) => _Handler(() => Stream.value(const Pass(Row('r1', 'x')))))],
        deps: 'deps',
        system: const SystemPolicy(strictAccept: true),
      );

      for (final type in ['application/x-ndjson', 'text/csv']) {
        test('the stream form $type passes accept_matches', () async {
          final res = await strict().send(MkRequest.get('/rows').accept(type));
          expect(res, hasStatus(200));
          expect(res.contentType?.essence, type);
        });
      }

      test('another type gives 406', () async {
        final refused = await strict().send(MkRequest.get('/rows').accept('image/png'));
        expect(refused, hasStatus(406));
        expect(refused.trace, haltedAt(.acceptMatches));
      });
    });

    test('App.build fails for a stream on a route that is not a GET, or with work that writes', () {
      final built = buildStreams();
      expect(
        built.issuesOrNull!.map((issue) => issue.kind),
        containsAll([
          const Inconsistent(['method', 'responses'], 'stream_needs_get'),
          const Inconsistent(['work.readOnly', 'responses'], 'stream_needs_read_only'),
        ]),
      );
    });
  });
}

/// Builds an app with a stream on a POST, and a stream on a GET with work that writes.
Checked<App<String, String>> buildStreams() => App.build<String, String>(
  routes: [
    Route.of(stream(method: HttpMethod.post), (_) => const _Handler(Stream.empty)),
    Route.of(
      const Endpoint<String>(
        name: 'StreamWrites',
        method: HttpMethod.get,
        path: '/writes',
        incoming: RequestContract<String>(name: 'IncomingNothing', read: _nothing),
        authentication: .none,
        responses: {200: ResponseSpec.stream(Row.contract)},
      ),
      (_) => const _Handler(Stream.empty),
      work: const WorkOptions(readOnly: false),
      writesBecause: 'a test',
    ),
  ],
  root: 'root',
  work: FakeUnitOfWork<String>(),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
);

Checked<String> _nothing(RequestReader r) => r.build(() => '');

final class _Handler extends ActionHandler<String> {
  const _Handler(this.items);

  final Stream<Checked<Row>> Function() items;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.ok(StreamedPayload(Row.contract, items()));
}

/// Gives a body of bytes in place of the stream.
final class _ReplaceBody implements Interceptor<String> {
  @override
  Future<RawResponse> intercept(Exchange<String> exchange, Next<String> next) async {
    final response = await next(exchange);
    return RawResponse(status: response.status, headers: response.headers, body: const EncodedBody.bytes([1]));
  }
}

/// Adds a header with CR and LF, so the safety net replaces the response.
final class _UnsafeHeader implements Interceptor<String> {
  @override
  Future<RawResponse> intercept(Exchange<String> exchange, Next<String> next) async {
    final response = await next(exchange);
    return RawResponse(
      status: response.status,
      headers: Headers.of({
        ...response.headers.toMap(),
        'x-bad': ['a\r\nb'],
      }),
      body: response.body,
    );
  }
}
