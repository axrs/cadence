# cadence_test_gen

The optional code generator of `cadence_test`. It reads `@Mk`, and writes the test classes of an interface with
`build_runner`, in the hand-written fake pattern of `cadence_test`.

## What it does

- **Call classes.** A sealed class of the calls, and one call class for each method.
- **The mock.** `Mk<Interface>`, with one `MkQueue` for each answer type of the methods.
- **The fake.** `Fake<Interface>.handler(answer)`, which gives each call to a function.

## Install

Add the package to the `dev_dependencies` of the service:

```yaml
dev_dependencies:
  build_runner: ^2.15.1
  cadence_test: ^1.0.0
  cadence_test_gen: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add dev:build_runner dev:cadence_test dev:cadence_test_gen` adds it.

## Example

Annotate a library of the tests:

<!-- sample: ../../documentation/samples/test/packages/cadence_test_gen/mk_product_store.dart#library -->
```dart
// test/support/mk_product_store.dart
@Mk([ProductStore])
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';

import 'shop_service.dart';

part 'mk_product_store.mk.g.dart';
```

[example/README.md](example/README.md) has one more example.

## What it writes

Add `cadence_test_gen` and `build_runner` to `dev_dependencies`, and run `dart run build_runner build`. The part
file has:

- `sealed class ProductStoreCall`.
- A call class for each method, for example `FindByIdCall` for `findById`. It has a field for each parameter, and
  its constructor takes the positional parameters in their sequence and the named parameters by name.
- `MkProductStore`, with one `MkQueue` for each answer type of the methods. If all methods give one type, the queue
  is `mk`. Else the name of each queue comes from its type: `Checked<Product?>` gives `mkProductOrNull`, and
  `Checked<List<Product>>` gives `mkListOfProduct`. `unused` and `describe()` cover all queues, so
  `expect(store, allAnswersUsed)` works.
- `FakeProductStore.handler(answer)`, which gives each call to the function `answer`, and records nothing.

The generated mock answers each method from the queue of its type. A hand-written mock can answer more methods from
one queue and change the answer, as the `MkProductStore` of the example shop does.

Each method of the interface must give a `Future`. A generic method, a getter and a setter are not supported. If two
interfaces of one library have a method with the same name, put them in two libraries. A method cannot have the name
of a member of the test classes: `unused`, `describe`, `answer` or `handler`. An interface with no method is an error.

The library of the annotation must import the libraries of the types that the methods use, because the part file
uses its imports.

## Its place in the packages

- It depends on `analyzer`, `build` and `dart_style`. The generated code uses `cadence_test`.
- It is optional: a hand-written mock in the same pattern needs no generator.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Testing handlers](../../documentation/testing/handlers.md)
- [`cadence_test`](../cadence_test/README.md): the hand-written fake pattern
