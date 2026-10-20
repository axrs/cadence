/// The samples of the guide to idempotency keys.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A transfer of money between two accounts.
final class Transfer {
  /// Makes the transfer.
  const Transfer(this.id, {required this.to, required this.amountCents});

  /// The id, for example `trf_1`.
  final String id;

  /// The account that gets the money.
  final String to;

  /// The amount, in cents.
  final int amountCents;

  /// The contract of the response.
  static const contract = Contract<Transfer>(name: 'Transfer', schema: ObjectRule(_read), toData: _toData);

  static Checked<Transfer> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    final to = f.required('to', const TextRule());
    final amountCents = f.required('amountCents', const Integer());
    return f.build(() => Transfer(id(), to: to(), amountCents: amountCents()));
  }

  static Object? _toData(Transfer t) => {'id': t.id, 'to': t.to, 'amountCents': t.amountCents};
}

/// A request for a transfer.
typedef IncomingTransfer = ({String to, int amountCents});

Checked<IncomingTransfer> _readTransfer(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingTransfer>(_body));
  return r.build(() => body());
}

Checked<IncomingTransfer> _body(ObjectReader f) {
  final to = f.required('to', const TextRule(minLength: 1));
  final amountCents = f.required('amountCents', const Integer(min: 1));
  return f.build(() => (to: to(), amountCents: amountCents()));
}

/// The transfers that the bank did, in sequence. The tests count them.
typedef BankDeps = ({List<Transfer> transfers});

// #docregion required
/// `POST /transfers`. A client must send a key, because a second transfer costs real money.
const createTransfer = Endpoint<IncomingTransfer>.post(
  '/transfers',
  name: 'CreateTransfer',
  incoming: RequestContract(name: 'IncomingTransfer', read: _readTransfer, body: BodyRule.required),
  authentication: Authentication.required,
  idempotency: Idempotency.required(retention: Duration(hours: 48)),
  responses: {
    201: ResponseSpec.of(Transfer.contract, headers: {'location'}),
  },
);
// #enddocregion required

// #docregion handler
/// Makes a transfer. The handler has no code for keys: the engine runs it one time for each key.
final class CreateTransferHandler extends ActionHandler<IncomingTransfer> {
  /// Makes the handler.
  const CreateTransferHandler(this.deps);

  /// The transfers.
  final BankDeps deps;

  @override
  Future<Reply> handle(IncomingTransfer incoming, RequestContext ctx) async {
    final transfer = Transfer('trf_${deps.transfers.length + 1}', to: incoming.to, amountCents: incoming.amountCents);
    deps.transfers.add(transfer);
    return Reply.created(Transfer.contract.of(transfer), location: Uri.parse('/transfers/${transfer.id}'));
  }
}
// #enddocregion handler

// #docregion scope
/// `POST /donations`. An anonymous caller can give money, so the key is in the scope of the client id.
const createDonation = Endpoint<IncomingTransfer>.post(
  '/donations',
  name: 'CreateDonation',
  incoming: RequestContract(name: 'IncomingDonation', read: _readTransfer, body: BodyRule.required),
  authentication: Authentication.none,
  idempotency: Idempotency.optional(scope: IdempotencyScope.by(clientIdOf, name: 'client_id')),
  responses: {
    201: ResponseSpec.of(Transfer.contract, headers: {'location'}),
  },
);

/// Gives the id of the client from the header `X-Client-Id`.
String clientIdOf(RequestParts parts) => parts.headers['x-client-id']?.firstOrNull ?? '';
// #enddocregion scope

/// The routes of the bank.
const bankRoutes = <Route<Object?, BankDeps>>[
  Route<IncomingTransfer, BankDeps>.of(createTransfer, CreateTransferHandler.new),
  Route<IncomingTransfer, BankDeps>.of(createDonation, CreateTransferHandler.new),
];
