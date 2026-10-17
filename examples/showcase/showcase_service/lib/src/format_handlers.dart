/// The handlers of the formats.
library;

import 'package:cadence/cadence.dart';
import 'package:showcase_contracts/showcase_contracts.dart';

/// A handler that gives `200` with the same message for each request.
final class MessageHandler extends ActionHandler<void> {
  /// Makes the handler with the [message].
  const MessageHandler(this.message);

  /// The text of the message.
  final String message;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.ok(OutgoingMessage.contract.of(OutgoingMessage(message)));
}

/// The message of `GET /formats/compressed`: 2,000 characters, more than the minimum size of the compression.
final largeMessage = 'cadence ' * 250;
