// The union sample of the README of `cadence_contract_gen`. The file `payment_method.g.dart` is the output of
// build_runner. Run `dart run build_runner build` in `documentation/samples` to write it again.
import 'package:cadence_contract/cadence_contract.dart';

part 'payment_method.g.dart';

// #docregion union
@UnionContract(discriminator: 'type', unknown: IncomingPaymentMethod.other)
sealed class IncomingPaymentMethod {
  const IncomingPaymentMethod();

  static const contract = _$IncomingPaymentMethodContract;

  static IncomingPaymentMethod other(String type, Map<String, Object?> data) => OtherPayment(type, data);
}

@Variant('card')
final class CardPayment extends IncomingPaymentMethod {
  const CardPayment({required this.token});

  @Sensitive()
  final String token;
}
// #enddocregion union

/// A payment of a type that the app does not know. It has no `@Variant`, so it gives its own Data.
final class OtherPayment extends IncomingPaymentMethod {
  /// Makes the payment.
  const OtherPayment(this.type, this.data);

  /// The type.
  final String type;

  /// The other keys.
  final Map<String, Object?> data;

  /// Gives the Data of the payment.
  Map<String, Object?> toData() => {'type': type, ...data};
}
