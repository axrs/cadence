/// The two other systems of the saga: the payment gateway and the warehouse, with versions in memory.
library;

import 'package:cadence_contract/cadence_contract.dart';

// #docregion systems
/// The result of a charge: a charge id, or a decline.
sealed class ChargeResult {
  const ChargeResult();
}

/// The card paid. [chargeId] is the id of the charge in the gateway.
final class Charged extends ChargeResult {
  /// Makes the result.
  const Charged(this.chargeId);

  /// The id of the charge.
  final String chargeId;
}

/// The bank declined the card. A retry does not change the answer.
final class Declined extends ChargeResult {
  /// Makes the result.
  const Declined(this.reason);

  /// The reason of the bank.
  final String reason;
}

/// The payment gateway. Each call takes an idempotency `key`, so a retry does not charge two times.
abstract interface class PaymentGateway {
  /// Charges `amountCents` for the order. A `Fail` is a failure that can pass, for example a timeout.
  Future<Checked<ChargeResult>> charge(String orderId, int amountCents, {required String key});

  /// Gives the money of the charge `chargeId` back. A `Fail` is a failure that can pass.
  Future<Checked<void>> refund(String chargeId, {required String key});
}

/// The warehouse. Each call takes an idempotency `key`.
abstract interface class Warehouse {
  /// Reserves `quantity` items of `sku`. Gives `false` if there are not enough items. A `Fail` is a failure that
  /// can pass.
  Future<Checked<bool>> reserve(String sku, int quantity, {required String key});
}
// #enddocregion systems

/// A [PaymentGateway] in memory. Set [decline] or [failures] to test the other paths.
final class MemoryPaymentGateway implements PaymentGateway {
  /// If `true`, each new charge is declined.
  bool decline = false;

  /// The number of calls that fail with `Unavailable` before a call passes.
  int failures = 0;

  /// The charge id of each key.
  final charges = <String, String>{};

  /// The id of each refunded charge, by key.
  final refunds = <String, String>{};

  @override
  Future<Checked<ChargeResult>> charge(String orderId, int amountCents, {required String key}) async {
    if (failures > 0) return _unavailable();
    if (charges[key] case final id?) return Pass(Charged(id));
    if (decline) return const Pass(Declined('insufficient funds'));
    return Pass(Charged(charges[key] = 'ch_${charges.length + 1}'));
  }

  @override
  Future<Checked<void>> refund(String chargeId, {required String key}) async {
    if (failures > 0) return _unavailable();
    refunds[key] = chargeId;
    return Checked.ok;
  }

  Checked<T> _unavailable<T>() {
    failures--;
    return Fail(Issues.single(const Unavailable()));
  }
}

/// A [Warehouse] in memory, with the [stock] of each SKU.
final class MemoryWarehouse implements Warehouse {
  /// Makes the warehouse with the [stock].
  MemoryWarehouse(this.stock);

  /// The number of items of each SKU.
  final Map<String, int> stock;

  final _done = <String, bool>{};

  @override
  Future<Checked<bool>> reserve(String sku, int quantity, {required String key}) async {
    if (_done[key] case final reserved?) return Pass(reserved);
    final left = stock[sku] ?? 0;
    if (left < quantity) return Pass(_done[key] = false);
    stock[sku] = left - quantity;
    return Pass(_done[key] = true);
  }
}
