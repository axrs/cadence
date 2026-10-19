/// The feed of the catalog: a message to the team for each new product.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

/// Sends a message to the team. A real app posts it to a chat or a mail list.
abstract interface class ProductFeed {
  /// Sends the [message]. If the feed fails, the result is a `Fail`. This method does not throw.
  Future<Checked<void>> announce(String message);
}

/// A [ProductFeed] that keeps each message in [messages].
final class MemoryProductFeed implements ProductFeed {
  /// The messages, in the sequence that they came.
  final messages = <String>[];

  @override
  Future<Checked<void>> announce(String message) async {
    messages.add(message);
    return Checked.ok;
  }
}

/// A [ProductFeed] that writes each message to the standard output, for `cadence dev`.
final class StdoutProductFeed implements ProductFeed {
  /// Makes the feed.
  const StdoutProductFeed();

  @override
  Future<Checked<void>> announce(String message) async {
    stdout.writeln('feed: $message');
    return Checked.ok;
  }
}
