import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence/src/socket/socket_text.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/chat_socket.dart';

/// A sale: the time of the sale, the receipt in bytes, the price, and a ratio.
final class _Sale {
  const _Sale({required this.ratio});

  final double ratio;

  static final soldAt = DateTime.utc(2026, 12, 16, 9, 30);

  static const contract = Contract<_Sale>(name: 'Sale', schema: ObjectRule(_read), toData: _toData);

  // The rule of `ratio` accepts each double, also a double that is not finite.
  static Checked<_Sale> _read(ObjectReader f) {
    f
      ..required('soldAt', const Timestamp())
      ..required('receipt', const Bytes())
      ..required('price', const DecimalRule());
    final ratio = f.required('ratio', const _AnyDouble());
    return f.build(() => _Sale(ratio: ratio.value));
  }

  static Object? _toData(_Sale sale) => {
    'soldAt': DataTimestamp(soldAt),
    'receipt': DataBytes([1, 2, 3]),
    'price': DataDecimal(BigInt.from(1999), 2),
    'ratio': sale.ratio,
  };
}

/// A rule that accepts each double. `Number` refuses a double that is not finite, so the tests need this rule to
/// give the JSON codec a value that it cannot write.
final class _AnyDouble extends Schema<double> {
  const _AnyDouble();

  @override
  Checked<double> check(ParseContext context, Object? data) =>
      data is double ? Pass(data) : const Number().check(context, data);

  @override
  SchemaDescription describe() => const Number().describe();
}

const _sales = SocketMessages<ChatText, _Sale>(incoming: ChatText.contract, outgoing: _Sale.contract);

const _salesSocket = Endpoint<String>.socket(
  '/rooms/:room/chat',
  name: 'Sales',
  incoming: RequestContract<String>(name: 'IncomingOpenSales', read: _readRoom),
  messages: _sales,
  authentication: .required,
);

Checked<String> _readRoom(RequestReader r) {
  final room = r.path('room', const TextRule());
  return r.build(() => room.value);
}

/// Answers each message with a sale. The text `infinite` answers with a ratio that JSON cannot write.
final class _SalesHandler extends SocketHandler<String, ChatText, _Sale> {
  const _SalesHandler();

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async => const Pass({});

  @override
  Future<Checked<void>> onMessage(ChatText message, SocketContext ctx) async {
    final ratio = message.text == 'infinite' ? double.infinity : 0.5;
    ctx.effects.send(_sales, ctx.connectionId, _Sale(ratio: ratio));
    return Checked.ok;
  }
}

const _conn = ConnectionId('conn_1');

/// Opens the socket `conn_1` of a sales app, and gives the runner and the texts that the socket got.
Future<(SocketRunner<Object?, Object?>, List<String>)> _openSales() async {
  final (sockets, got) = (LocalSockets(), <String>[]);
  final app = App.build<Object?, Object?>(
    routes: [Route.of(_salesSocket, (deps) => const _SalesHandler())],
    root: null,
    work: const UnitOfWork.none(reason: 'a test'),
    authenticator: const HeaderAuth(),
    sockets: Sockets(store: InMemoryConnectionStore(), sender: sockets),
  ).valueOrNull!;
  sockets.reserve(_conn);
  expect((await app.handle(open('lobby', user: 'ada', connectionId: 'conn_1'))).response.status, 101);
  sockets.attach(_conn, send: got.add, close: () async {});
  return (SocketRunner(app), got);
}

void main() {
  test('a message with a timestamp, bytes and a decimal arrives as JSON', () async {
    final (runner, got) = await _openSales();
    expect(await runner.message(_conn, '{"text":"hi"}'), isA<Pass<void>>());
    expect(got.map(jsonDecode), [
      {'soldAt': '2026-12-16T09:30:00.000Z', 'receipt': 'AQID', 'price': '19.99', 'ratio': 0.5},
    ]);
  });

  test('a message that JSON cannot write fails the work, and the socket gets an error, not the message', () async {
    final (runner, got) = await _openSales();
    final sent = await runner.message(_conn, '{"text":"infinite"}');
    expect(sent.issuesOrNull?.first.code, 'cadence.unexpected');
    expect(got.map((text) => (jsonDecode(text) as Map<String, Object?>)['type']), ['error']);
  });

  test('SocketSend.of gives the Fail of the JSON codec when the handler records the message', () {
    final send = SocketSend.of(_sales, _conn, const _Sale(ratio: double.nan));
    expect(send.message.issuesOrNull?.first.code, 'cadence.unexpected');
  });

  test('socketText writes each kind of Data, and gives a Fail for a value that JSON cannot write', () {
    expect(socketText({'at': DataTimestamp(DateTime.utc(2026))}).valueOrNull, '{"at":"2026-01-01T00:00:00.000Z"}');
    expect(socketText(double.infinity), isA<Fail<String>>());
  });
}
