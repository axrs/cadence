/// The count of the requests in flight for the `concurrent` rate limits, in the memory of one process.
library;

import 'dart:async';
import 'dart:collection';

import 'package:cadence_contract/cadence_contract.dart';

/// The result of [ConcurrencyLimits.enter].
enum SlotEntry {
  /// The request got a slot at once.
  now,

  /// The request got a slot after a wait in the queue.
  afterWait,

  /// The engine refused the request: the queue was full, or the wait ended.
  refused,
}

/// The slots and the waits of one request. The engine makes one lease for each request.
///
/// Call [close] when the response ends. Then the lease releases each slot, and stops each wait.
final class ConcurrencyLease {
  final List<_Slot> _slots = [];
  final Set<_Waiter> _waiting = {};
  final List<void Function()> _releases = [];
  bool _isClosed = false;

  /// Whether [close] was called.
  bool get isClosed => _isClosed;

  /// Adds [release] to the work of [close]. If the lease is closed, calls [release] now. [release] must not throw.
  ///
  /// Use it for a count that is not a `concurrent` limit, for example the requests in flight of the process.
  void hold(void Function() release) {
    if (_isClosed) {
      release();
    } else {
      _releases.add(release);
    }
  }

  /// Releases each slot of the request, and refuses each wait of the request. A second call does nothing.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    for (final waiter in _waiting.toList()) {
      waiter.give(granted: false);
    }
    for (final slot in _slots.toList()) {
      // The gate counts the slots that it gave, so it needs the slot back.
      // ignore: avoid-passing-self-as-argument
      slot.gate.release(slot);
    }
    _slots.clear();
    for (final release in _releases) {
      release();
    }
    _releases.clear();
  }
}

/// Counts the requests in flight for each counter of a `concurrent` limit.
///
/// A counter has at most `RateLimit.limit` requests in flight. Up to `RateLimit.queue` requests wait in a first-in,
/// first-out queue, each for a maximum of `RateLimit.wait`. A wait does not poll: a request that ends gives its slot
/// to the first request in the queue. The count is in the memory of this process only.
final class ConcurrencyLimits {
  /// Makes the counts. The engine calls [onCount] after each change of the count of an endpoint and a policy.
  ConcurrencyLimits({this.onCount});

  /// Gets the endpoint, the policy and the new count of requests in flight. It must not throw.
  final void Function(String endpoint, String policy, int count)? onCount;

  final Map<String, _Gate> _gates = {};
  final Map<(String, String), int> _counts = {};

  /// The number of requests in flight for [policy] on [endpoint], for all keys.
  int inFlight(String endpoint, String policy) => _counts[(endpoint, policy)] ?? 0;

  /// Takes a slot of [limit] in the counter [bucket] for the request of [lease], on the [endpoint].
  ///
  /// If a slot is free, the result is [SlotEntry.now]. If the queue has space, the request waits for a slot for a
  /// maximum of `RateLimit.wait`. If it gets a slot, the result is [SlotEntry.afterWait]. Else the result is
  /// [SlotEntry.refused]. This method does not throw.
  Future<SlotEntry> enter(ConcurrencyLease lease, ConcurrentLimit limit, String bucket, {required String endpoint}) {
    if (lease.isClosed) return Future.value(SlotEntry.refused);
    final gate = _gates[bucket] ??= _Gate(this, bucket: bucket, limit: limit.limit, queue: limit.queue);
    if (gate.active < gate.limit) {
      gate.take(lease, endpoint, limit.name);
      return Future.value(SlotEntry.now);
    }
    if (gate.waiters.length >= gate.queue) return Future.value(SlotEntry.refused);
    final waiter = _Waiter(gate, lease, endpoint: endpoint, policy: limit.name);
    gate.waiters.add(waiter);
    lease._waiting.add(waiter);
    waiter.timer = Timer(limit.wait, () => waiter.give(granted: false));
    return waiter.done.future;
  }

  void _count(String endpoint, String policy, int change) {
    final key = (endpoint, policy);
    final count = (_counts[key] ?? 0) + change;
    if (count == 0) {
      _counts.remove(key);
    } else {
      _counts[key] = count;
    }
    try {
      onCount?.call(endpoint, policy, count);
    } on Object {
      // Drop the measurement. A metric must not change the count.
    }
  }
}

/// The slots and the queue of one counter.
final class _Gate {
  _Gate(this.owner, {required this.bucket, required this.limit, required this.queue});

  final ConcurrencyLimits owner;
  final String bucket;
  final int limit;
  final int queue;
  final Queue<_Waiter> waiters = Queue();
  int active = 0;

  void take(ConcurrencyLease lease, String endpoint, String policy) {
    active++;
    lease._slots.add(_Slot(this, endpoint, policy));
    owner._count(endpoint, policy, 1);
  }

  void release(_Slot slot) {
    active--;
    owner._count(slot.endpoint, slot.policy, -1);
    if (active < limit && waiters.isNotEmpty) waiters.first.give(granted: true);
    // Remove an empty counter. A counter by subject or by tenant would else stay in the memory.
    if (active == 0 && waiters.isEmpty) owner._gates.remove(bucket);
  }
}

/// One slot that a request holds.
final class _Slot {
  _Slot(this.gate, this.endpoint, this.policy);

  final _Gate gate;
  final String endpoint;
  final String policy;
}

/// One request in the queue of a counter.
final class _Waiter {
  _Waiter(this.gate, this.lease, {required this.endpoint, required this.policy});

  final _Gate gate;
  final ConcurrencyLease lease;
  final String endpoint;
  final String policy;
  final Completer<SlotEntry> done = Completer();
  Timer? timer;

  /// Ends the wait. If [granted] is true, the request takes a slot before the result goes to the request. Thus a
  /// lease that closes at the same time releases the slot.
  void give({required bool granted}) {
    if (done.isCompleted) return;
    timer?.cancel();
    gate.waiters.remove(this);
    lease._waiting.remove(this);
    if (granted) gate.take(lease, endpoint, policy);
    done.complete(granted ? SlotEntry.afterWait : SlotEntry.refused);
    if (!granted && gate.active == 0 && gate.waiters.isEmpty) gate.owner._gates.remove(gate.bucket);
  }
}
