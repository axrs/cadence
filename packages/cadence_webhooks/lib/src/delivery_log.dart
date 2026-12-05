part of 'webhook_authenticator.dart';

/// The log of the deliveries that a [ReplayWindow] accepted.
///
/// If the app runs in more than one process, give a log that the processes share. Redis and DynamoDB are examples.
/// The method [record] must record the key and examine it in one atomic step. Else two copies that arrive at the
/// same time can both pass.
abstract interface class DeliveryLog {
  /// Records the [key] until [expiresAt], at the time [now].
  ///
  /// Gives `Pass(true)` if the log did not have the [key], or had it only until a time before [now]. Gives
  /// `Pass(false)` if the log has the [key] already. If the log cannot record the key, gives a `Fail`, and the
  /// authenticator refuses the request. This method does not throw.
  Future<Checked<bool>> record(String key, {required DateTime now, required DateTime expiresAt});
}

/// A [DeliveryLog] in the memory of the process.
///
/// The log removes the keys that expired after each 256 calls of [record]. Only a delivery with a correct signature
/// goes into the log, so a caller with no secret cannot fill it.
final class InMemoryDeliveryLog implements DeliveryLog {
  /// Makes an empty log.
  InMemoryDeliveryLog();

  final Map<String, DateTime> _expiries = {};
  var _calls = 0;

  /// The number of keys in the log, also keys that expired and are not removed yet.
  int get size => _expiries.length;

  @override
  Future<Checked<bool>> record(String key, {required DateTime now, required DateTime expiresAt}) async {
    if (++_calls % _sweepEvery == 0) _expiries.removeWhere((_, expiry) => !expiry.isAfter(now));
    final expiry = _expiries[key];
    if (expiry != null && expiry.isAfter(now)) return const Pass(false);
    _expiries[key] = expiresAt;
    return const Pass(true);
  }

  static const _sweepEvery = 256;

  @override
  String toString() => 'InMemoryDeliveryLog($size keys)';
}
