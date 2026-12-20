# cadence_contract_gen

The code generator for cadence contracts. It reads the annotations of `cadence_contract`, and writes the contract of
each annotated class with `build_runner`.

## What it does

- **Contracts from classes.** `@IncomingBody`, `@IncomingRequest`, `@OutgoingContract`, `@RowContract` and
  `@UnionContract` give the contract of a class.
- **Rules from types.** A field gets its rule from its Dart type, or from its `@Rule`.
- **Members.** The generated mixin gives `==`, `hashCode`, `copyWith`, `toString` and `describe`.
- **Clients.** A request contract also gets `toRequest`, so a client makes the request from it.
- **Typed client results.** The builder `client_responses` writes a sealed result type, a sealed issue type and a
  typed call for each endpoint. Turn it on in the client package, with the option `endpoints` that names the endpoint
  libraries of the contracts package. The contracts package then needs only `cadence_contract` (see
  [The Dart client](../../documentation/clients/dart-client.md)).

## Install

Add the package to the `dev_dependencies` of the service:

```yaml
dev_dependencies:
  build_runner: ^2.15.1
  cadence_contract_gen: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add dev:build_runner dev:cadence_contract_gen` adds it.

## Example

An annotated body. `build_runner` writes its contract in the part file:

<!-- sample: ../../documentation/samples/lib/guides/generated_contracts.dart#body -->
```dart
/// The body of a request that makes a note.
@IncomingBody(name: 'IncomingCreateNoteBody')
final class IncomingCreateNoteBody with _$IncomingCreateNoteBodyMembers {
  /// Makes the body.
  const IncomingCreateNoteBody({required this.title, this.colour = NoteColour.yellow, this.pinned});

  /// The title of the note.
  @Rule(NoteRules.title)
  final String title;

  /// The colour of the note. If the key is not there, the note is yellow.
  @Default(NoteColour.yellow)
  final NoteColour colour;

  /// Whether the note stays at the top. The key can be absent.
  final bool? pinned;

  /// The contract of the body.
  static const contract = _$IncomingCreateNoteBodyContract;
}
```

[example/README.md](example/README.md) has one more example.

## The rules of the fields

| Dart type | Rule | Data |
|---|---|---|
| `String`, `int`, `double`, `num`, `bool` | `TextRule`, `Integer`, `Number`, `Number`, `Flag` | the value |
| `DateTime`, `Uint8List` | `Timestamp`, `Bytes` | `DataTimestamp`, `DataBytes` |
| an `enum` | `Choice`, with the `@WireName` of each value | the wire name |
| `List<T>`, `Set<T>` | `Many` (`unique: true` for a set, `csv: true` for `@Query(csv: true)`) | a list. A `Set` must be the type of the field itself: a `Set` inside a `List`, a `Map` or a `Patch` is an error |
| `Map<String, V>` | `MapOf` | a map |
| a class with a contract annotation | the `schema` of its `contract` | the `toData` of its `contract` |

A `sealed` class with `@UnionContract` becomes a `Union` rule. Mark each subclass with `@Variant('type')`. A variant
reads its fields like an incoming body: it is strict, and a nullable field can be absent. A subclass with no
`@Variant`, for example the value that `unknown` makes, needs a method `toData`.

<!-- sample: ../../documentation/samples/test/packages/cadence_contract_gen/payment_method.dart#union -->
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

<!-- sample: ../../documentation/samples/test/packages/cadence_contract_gen/outgoing_price.dart#file -->
```dart
import 'package:cadence_contract/cadence_contract.dart';

import 'money_rules.dart';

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

## Its place in the packages

- It depends on `analyzer`, `build` and `dart_style`.
- The generated code imports only `cadence_contract`. Thus a `<app>_contracts` package can use it, and a client can
  share the contracts.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Generated contracts](../../documentation/guides/generated-contracts.md)
- [Moving to generated contracts](../../documentation/migration/to-generated-contracts.md)
