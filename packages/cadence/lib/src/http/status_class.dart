/// The class of an HTTP status code.
library;

/// The class of an HTTP status code, from its first digit.
///
/// This type has the same values and ranges as the `StatusClass` of treble.
enum StatusClass {
  /// A status from 100 to 199.
  informational,

  /// A status from 200 to 299.
  success,

  /// A status from 300 to 399.
  redirection,

  /// A status from 400 to 499.
  clientError,

  /// A status from 500 to 599.
  serverError,

  /// A status that is less than 100 or more than 599.
  unknown
  ;

  /// Returns the class of [status].
  static StatusClass of(int status) => switch (status) {
    >= 100 && < 200 => informational,
    >= 200 && < 300 => success,
    >= 300 && < 400 => redirection,
    >= 400 && < 500 => clientError,
    >= 500 && < 600 => serverError,
    _ => unknown,
  };
}
