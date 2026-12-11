/// A handler that holds, throws or streams, as the path of the request tells. The tests of the limits of the
/// requests in flight use it.
library;

import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

Checked<String> readMode(RequestReader r) {
  final mode = r.path('mode', const TextRule());
  return r.build(() => mode.value);
}

/// The requests that wait in the handler. Complete one to let its request end.
final held = <Completer<void>>[];

/// The controllers of the streams that the handler gave.
final streams = <StreamController<List<int>>>[];

/// A handler that does what the path tells:
///
/// - `hold`: waits until the test completes its completer in [held].
/// - `throws`: throws.
/// - `stream`: gives a stream that the test controls with [streams].
/// - another value: answers at once.
final class SlowHandler extends ActionHandler<String> {
  const SlowHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    switch (incoming) {
      case 'hold':
        final gate = Completer<void>();
        held.add(gate);
        await gate.future;
      case 'throws':
        throw StateError('the handler failed');
      case 'stream':
        final controller = StreamController<List<int>>();
        streams.add(controller);
        return Reply.ok(RawPayload(EncodedBody.stream(controller.stream, contentType: 'text/plain')));
    }
    return const Reply.noContent();
  }
}
