/// The handlers of the conventions.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:showcase_contracts/showcase_contracts.dart';

/// The handler of `POST /conventions/orders`. Each call makes a new order number.
final class OrderHandler extends ActionHandler<IncomingNote> {
  /// Makes the handler that counts the orders in [orders].
  const OrderHandler(this.orders);

  /// The number of orders so far.
  final List<String> orders;

  @override
  Future<Reply> handle(IncomingNote incoming, RequestContext ctx) async {
    orders.add(incoming.title);
    final id = 'ord_${orders.length}';
    return Reply.created(
      OutgoingMessage.contract.of(OutgoingMessage('order $id for ${incoming.title}')),
      location: Uri.parse('/conventions/orders/$id'),
    );
  }
}

/// The colours of the list.
const colours = ['amber', 'black', 'blue', 'cyan', 'green', 'red', 'white'];

/// The keyset of the colours. It pages the list in memory, with the rules of a database.
final _keyset = InMemoryKeyset<String, ColourSort>(sorts: {ColourSort.name: (colour) => colour}, tieBreaker: (c) => c);

/// The handler of `GET /conventions/colours`.
final class ColourHandler extends ActionHandler<ColourPage> {
  /// Makes the handler.
  const ColourHandler();

  @override
  Future<Reply> handle(ColourPage incoming, RequestContext ctx) async =>
      Reply.page(colourContract, _keyset.page(colours, incoming));
}

/// Gives a greeting. The flag `warm-greeting` selects the text.
final class GreetingHandler extends ActionHandler<void> {
  /// Makes the handler.
  const GreetingHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    final text = ctx.flags.isOn(ShowcaseFlags.warmGreeting) ? 'Kia ora, and welcome' : 'Hello';
    return Reply.ok(OutgoingMessage.contract.of(OutgoingMessage(text)));
  }
}
