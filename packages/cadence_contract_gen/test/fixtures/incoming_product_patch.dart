// The annotated classes of a PATCH body that the generator reads in the tests. The file `incoming_product_patch.g.dart`
// is the output of build_runner. Run `dart run build_runner build` in this package to write it again.
import 'package:cadence_contract/cadence_contract.dart';

part 'incoming_product_patch.g.dart';

/// A change to a product, as a JSON merge patch. The amount and the currency of the price come together.
@IncomingBody(name: 'IncomingProductPatch')
@Together(['amount', 'currency'])
final class IncomingProductPatch with _$IncomingProductPatchMembers {
  /// Makes the change.
  const IncomingProductPatch({
    this.name = const Patch.absent(),
    this.note = const Patch.absent(),
    this.amount = const Patch.absent(),
    this.currency = const Patch.absent(),
    this.remindAt = const Patch.absent(),
  });

  /// The contract.
  static const contract = _$IncomingProductPatchContract;

  /// The new name. A product must have a name.
  @Rule(TextRule(minLength: 1, maxLength: 50))
  final Patch<String> name;

  /// The new note. `null` clears it.
  @Rule(TextRule(maxLength: 200))
  final Patch<String?> note;

  /// The new amount in minor units.
  @Rule(Integer(min: 0))
  final Patch<int?> amount;

  /// The new currency.
  @WireKey('currency_code')
  @Rule(TextRule(pattern: r'^[A-Z]{3}$', patternName: 'currency'))
  final Patch<String?> currency;

  /// The new time of the reminder. `null` clears it.
  final Patch<DateTime?> remindAt;
}
