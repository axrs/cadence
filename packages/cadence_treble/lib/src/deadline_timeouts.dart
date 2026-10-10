/// The time limits of an outbound call, from the deadline of the request.
library;

import 'package:cadence/cadence.dart' as cadence;
import 'package:treble/treble.dart' as treble;

/// Gives the time limits of a treble call inside a handler.
extension DeadlineTimeouts on cadence.RequestContext {
  /// Gives the limits of [policy], cut so that the call ends [margin] before the deadline of the request.
  ///
  /// Each limit is the smaller of the limit of [policy] and the time to the deadline, less the [margin]. If the
  /// request has no deadline, gives [policy]. If the time is less than the margin, each limit is 1 millisecond.
  /// Then the call stops at once with a `TimeoutFailure`, which `checked()` makes `UpstreamTimedOut`.
  ///
  /// ```dart
  /// final rate = await api.get('/rates', timeouts: ctx.timeouts()).checked(service: 'rates');
  /// ```
  treble.Timeouts timeouts({
    treble.Timeouts policy = const treble.Timeouts(),
    Duration margin = const Duration(milliseconds: 250),
    cadence.Clock clock = const cadence.Clock.system(),
  }) {
    final deadline = this.deadline;
    if (deadline == null) return policy;
    var left = deadline.difference(clock.now()) - margin;
    if (left < const Duration(milliseconds: 1)) left = const Duration(milliseconds: 1);
    Duration cut(Duration? limit) => limit == null || limit > left ? left : limit;
    return treble.Timeouts(connect: cut(policy.connect), socket: cut(policy.socket), request: cut(policy.request));
  }
}
