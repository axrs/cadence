/// The decode of the query of a request.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Gives each parameter of the query of [uri], with all its values in their sequence.
///
/// `Uri.parse` keeps an escape such as `%FF`, because it is two hexadecimal digits. But the escaped bytes must also
/// be UTF-8 text. If an escape of a name or a value does not decode, the result is a `Fail`.
/// The `Fail` has `Malformed('query')` and the source `query`, which gives `400`. This function does not throw.
Checked<Map<String, List<String>>> decodeQuery(Uri uri) {
  try {
    return Pass(uri.queryParametersAll);
  } on FormatException {
    return Fail(Issues.single(const Malformed('query'), source: .query));
  } on ArgumentError {
    return Fail(Issues.single(const Malformed('query'), source: .query));
  }
}
