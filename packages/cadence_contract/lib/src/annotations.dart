/// The annotations for the contract generator.
///
/// These classes are declarations only. The generator reads them in a later phase. Until then, they have no effect.
library;

/// Marks a nullable field of an incoming contract that must be present.
///
/// The key must be in the object, but its value can be `null`. Without this annotation, an incoming `T?` field can
/// be absent. The generator reads the field with `ObjectReader.nullable`.
///
/// ```dart
/// @Present() final IncomingAddress? billing;   // null means "the same as shipping"
/// ```
final class Present {
  /// Makes the annotation.
  const Present();
}

/// Marks a field of an incoming request that comes from the cookie [name].
///
/// The generator reads the field with `RequestReader.cookie`. The name is not `Cookie`, because that name is common
/// in other packages.
///
/// ```dart
/// @CookieParam('session') final String? session;
/// ```
final class CookieParam {
  /// Makes the annotation for the cookie [name].
  const CookieParam(this.name);

  /// The name of the cookie.
  final String name;
}

/// Marks an `IssueKind` class with its [code] and its [status].
///
/// The generator writes the `static const info` of the class, and its `fromParams` function. The name is not
/// `Issue`, because `Issue` is a class of this package.
///
/// ```dart
/// @IssueCode('shop.sku_taken', status: 409)
/// final class SkuTaken extends IssueKind { … }
/// ```
final class IssueCode {
  /// Makes the annotation for the [code] with the [status].
  const IssueCode(this.code, {required this.status});

  /// The code of the issue, for example `shop.sku_taken`. The code has the prefix of the app.
  final String code;

  /// The HTTP status that the kind gives.
  final int status;
}
