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
/// - `Mk<Interface>`, with one `MkQueue` for each answer type. If all methods give one type, the queue is `mk`.
///   Else the name of each queue comes from its type: `Checked<Note?>` gives `mkNoteOrNull`.
/// - `Fake<Interface>.handler`, which gives each call to a function and records nothing.
final class Mk {
  /// Makes the annotation for the [interfaces].
  const Mk(this.interfaces);

  /// The interfaces. Each method of an interface must give a `Future`.
  final List<Type> interfaces;
}
