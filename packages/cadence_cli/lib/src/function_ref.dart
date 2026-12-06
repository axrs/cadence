part of 'cadence_config.dart';

/// A reference to a top-level function in a library, in the form `package:shop_service/app.dart#buildShopApp`.
///
/// The name can also be a static member of a class, for example `ShopConfig.contract`.
final class FunctionRef {
  /// Makes the reference to the function [name] in the [library].
  const FunctionRef(this.library, this.name);

  /// The URI of the library, for example `package:shop_service/app.dart`.
  final Uri library;

  /// The name of the function, for example `buildShopApp`.
  final String name;

  /// The name of the package of the [library], for example `shop_service`.
  String get package => library.pathSegments.first;

  static final _pattern = RegExp(
    r'^(package:[a-z_][a-z0-9_]*/[^#\s]+\.dart)#([A-Za-z_$][A-Za-z0-9_$]*(?:\.[A-Za-z_$][A-Za-z0-9_$]*)?)$',
  );

  /// The format of a reference, for the issues.
  static const format = Format.pattern('function reference');

  /// Reads a reference from [text].
  ///
  /// If the text is not in the form `package:<package>/<path>.dart#<function>`, gives `Fail` with `InvalidFormat`.
  static Checked<FunctionRef> parse(String text, {IssuePath at = .root}) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) {
      return Fail(
        Issues.of(
          Issue(
            const InvalidFormat(format),
            at: at,
            received: Recorded(text),
            hint: const Because(
              'The value names no function. Give package:<package>/<path>.dart#<function>, for example '
              'package:shop/app.dart#buildApp.',
            ),
          ),
        ),
      );
    }
    return Pass(FunctionRef(Uri.parse(match[1]!), match[2]!));
  }

  @override
  bool operator ==(Object other) => other is FunctionRef && other.library == library && other.name == name;

  @override
  int get hashCode => Object.hash(library, name);

  @override
  String toString() => '$library#$name';
}
