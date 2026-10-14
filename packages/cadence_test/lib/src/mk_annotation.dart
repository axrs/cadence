/// The annotation of the optional generator of `Mk*` and `Fake*` classes.
library;

/// Tells `cadence_test_gen` to write the test classes of each interface in [interfaces].
///
/// Put the annotation on a library of the tests, not on the interface. Thus the code of the app does not import
/// `cadence_test`. Add the part file, and import the libraries of the types that the methods use:
///
/// ```dart
/// @Mk([ProductStore])
/// library;
///
/// import 'package:shop_service/shop_service.dart';
///
/// part 'mk_product_store.g.dart';
/// ```
///
/// The generator writes these classes for each interface:
///
/// - A sealed class `<Interface>Call`, and a call class `<Method>Call` for each method.
final class Mk {
  /// Makes the annotation for the [interfaces].
  const Mk(this.interfaces);

  /// The interfaces. Each method of an interface must give a `Future`.
  final List<Type> interfaces;
}
