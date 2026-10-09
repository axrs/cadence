# cadence_contract_gen

The code generator for cadence contracts. It reads the annotations of `cadence_contract` and writes the contract of
each annotated class with `build_runner`.

Status: **pre-release**. This version writes flat contracts. A field gets its rule from its Dart type, or from its
`@Rule`:

| Dart type | Rule | Data |
|---|---|---|
| `String`, `int`, `double`, `num`, `bool` | `TextRule`, `Integer`, `Number`, `Number`, `Flag` | the value |
| `DateTime`, `Uint8List` | `Timestamp`, `Bytes` | `DataTimestamp`, `DataBytes` |
| an `enum` | `Choice`, with the `@WireName` of each value | the wire name |
| `List<T>`, `Set<T>` | `Many` (`unique: true` for a set, `csv: true` for `@Query(csv: true)`) | a list |
| `Map<String, V>` | `MapOf` | a map |
| a class with a contract annotation | the `schema` of its `contract` | the `toData` of its `contract` |

A `sealed` class with `@UnionContract` becomes a `Union` rule. Mark each subclass with `@Variant('type')`. A variant
reads its fields like an incoming body: it is strict, and a nullable field can be absent. A subclass with no
`@Variant`, for example the value that `unknown` makes, needs a method `toData`.

```dart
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
```

```dart
import 'package:cadence_contract/cadence_contract.dart';

part 'outgoing_price.g.dart';

@OutgoingContract(name: 'OutgoingPrice')
final class OutgoingPrice {
  const OutgoingPrice({required this.amount, required this.currency});

  static const contract = _$OutgoingPriceContract;

  @Rule(MoneyRules.amount)
  final String amount;

  @WireKey('currency_code')
  @Rule(MoneyRules.currency)
  final String currency;
}
```

Add `cadence_contract_gen` and `build_runner` to `dev_dependencies`, and run `dart run build_runner build`. The
generated code uses only the public runtime API (`Contract`, `ObjectRule`, `RequestContract`), so you can write the
same contract by hand. The tests of this package compare each generated contract with a hand-written twin.

The generator collects each problem of each class, for example a field with no `@Rule`, or a `@Rule` that gives a
different type than the field. It writes no file for a library with a problem.
