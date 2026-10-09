// Unions with problems. The generator must report each problem. This file is not a fixture of build_runner.
import 'package:cadence_contract/cadence_contract.dart';

/// A union that is not `sealed`.
@UnionContract(discriminator: 'type')
abstract class OpenUnion {}

/// A union with a subclass that has no `@Variant` and no `toData`.
@UnionContract(discriminator: 'type')
sealed class BrokenUnion {
  const BrokenUnion();
}

/// A variant.
@Variant('one')
final class One extends BrokenUnion {
  /// Makes the variant.
  const One();
}

/// A subclass with no `@Variant`.
final class Plain extends BrokenUnion {
  /// Makes the subclass.
  const Plain();
}
