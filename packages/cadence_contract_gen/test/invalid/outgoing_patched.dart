// Annotated classes with problems of a PATCH body. The generator must report each problem. This file is not a
// fixture of build_runner, so no part file is written for it.
import 'package:cadence_contract/cadence_contract.dart';

/// A `Patch` field in an outgoing contract.
@OutgoingContract(name: 'OutgoingPatched')
final class OutgoingPatched {
  /// Makes the value.
  const OutgoingPatched({required this.name});

  /// A patch in a response.
  @Rule(TextRule())
  final Patch<String> name;
}

/// A nullable `Patch` field, and a group with a name that is not a field.
@IncomingBody(name: 'IncomingBadPatch')
@Together(['amount', 'price'])
final class IncomingBadPatch {
  /// Makes the value.
  const IncomingBadPatch({this.amount, required this.currency});

  /// A nullable patch.
  @Rule(Integer())
  final Patch<int>? amount;

  /// A good patch.
  @Rule(TextRule())
  final Patch<String> currency;
}
