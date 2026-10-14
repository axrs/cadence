# cadence_test_gen

The optional code generator of `cadence_test`. It reads `@Mk` and writes the test classes of an interface with
`build_runner`, in the hand-written fake pattern of `cadence_test`.

Status: **pre-release**.

```dart
// test/support/mk_product_store.dart
@Mk([ProductStore])
library;

import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';

part 'mk_product_store.mk.g.dart';
```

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
interfaces of one library have a method with the same name, put them in two libraries.

The library of the annotation must import the libraries of the types that the methods use, because the part file
uses its imports.
