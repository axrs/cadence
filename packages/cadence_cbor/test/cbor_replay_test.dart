import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const _key = '8e03978e-40d5-43e8-bc93-6894a57f9324';

/// A receipt with a timestamp, bytes and a decimal: the three types that JSON text does not keep.
final class _Receipt {
  _Receipt(this.at, this.code, this.total);
  final DateTime at;
  final Uint8List code;
  final DataDecimal total;

  static const contract = Contract<_Receipt>(name: 'Receipt', schema: ObjectRule(_read), toData: _toData);

  static Checked<_Receipt> _read(ObjectReader f) {
    final at = f.required('at', const Timestamp());
    final code = f.required('code', const Bytes());
    final total = f.required('total', const DecimalRule());
    return f.build(() => _Receipt(at.value, code.value, total.value));
  }

  static Object? _toData(_Receipt r) => {'at': DataTimestamp(r.at), 'code': DataBytes(r.code), 'total': r.total};
}

/// A receipt of a later version of the contract: it reads a field that the stored Data does not have.
final class _NewReceipt {
  const _NewReceipt();

  static const contract = Contract<_NewReceipt>(name: 'Receipt', schema: ObjectRule(_read), toData: _toData);

  static Checked<_NewReceipt> _read(ObjectReader f) {
    final tax = f.required('tax', const DecimalRule());
    return f.build(() => tax.value == tax.value ? const _NewReceipt() : const _NewReceipt());
  }

  static Object? _toData(_NewReceipt r) => const <String, Object?>{};
}

Checked<int> _readNothing(RequestReader r) => r.build(() => 0);

Route<Object?, String> _route(ResponseSpec spec) => Route<int, String>.of(
  Endpoint<int>.post(
    '/receipts',
    name: 'CreateReceipt',
    incoming: const RequestContract<int>(name: 'IncomingNothing', read: _readNothing),
    authentication: .required,
    idempotency: const Idempotency.required(),
    responses: {201: spec},
  ),
  (_) => const _Create(),
);

final class _Create extends ActionHandler<int> {
  const _Create();

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async => Reply.created(
    _Receipt.contract.of(
      _Receipt(DateTime.utc(2026, 12, 16, 9, 30), Uint8List.fromList([1, 2, 3]), DataDecimal(BigInt.from(1999), 2)),
    ),
    location: Uri.parse('/receipts/rcp_1'),
  );
}

void main() {
  late FakeIdempotencyStore store;
  setUp(() => store = FakeIdempotencyStore(clock: MkClock(DateTime.utc(2026, 12, 16))));

  App<String, String> app(ResponseSpec spec) => App.build<String, String>(
    routes: [_route(spec)],
    root: 'root',
    work: FakeUnitOfWork<String>(),
    codecs: CodecRegistry(const [CborCodec(), JsonCodec()], fallback: const JsonCodec()),
    authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    idempotency: IdempotencyKeys(store: (_) => store),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;

  Future<Handled> send(App<String, String> app) async => app.handle(
    MkRequest.post('/receipts').idempotencyKey(_key).accept('application/cbor').toRaw(codecs: app.codecs).valueOrNull!,
  );

  Future<List<int>> bytesOf(Handled handled) async => [...?handled.response.body.bytes];

  test('a CBOR replay has the same bytes as the first response', () async {
    final shop = app(const ResponseSpec.of(_Receipt.contract));
    final first = await send(shop);
    final replay = await send(shop);

    expect(replay.response.headers.first('idempotent-replayed'), 'true');
    expect(await bytesOf(replay), await bytesOf(first));
  });

  test('if the contract changed and does not read the stored Data, the replay sends it as it is', () async {
    final first = await send(app(const ResponseSpec.of(_Receipt.contract)));
    final replay = await send(app(const ResponseSpec.of(_NewReceipt.contract)));

    expect((first.response.status, replay.response.status), (201, 201));
    expect(replay.response.headers.first('idempotent-replayed'), 'true');
    expect(replay.trace, hasNote('idempotency.replay_types', 'stored'));
  });
}
