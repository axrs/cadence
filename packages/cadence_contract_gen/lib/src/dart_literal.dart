/// The Dart string literal of a text that comes from the user.
library;

/// Gives a Dart string literal of [text], in single quotes.
///
/// The function escapes a backslash, a quote, a `$` and a new line. Thus a key such as `$ref` or `it's` gives a
/// literal that compiles, and the literal gives the same text.
String dartLiteral(String text) =>
    "'${text.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$').replaceAll('\n', r'\n').replaceAll('\r', r'\r')}'";
