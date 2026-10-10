/// Test a treble client against cadence: a wire over an `MkApp`, and answers for `MkWire` with real problems.
///
/// ```dart
/// final client = CadenceClient(api: treble.Api(base: Uri.parse('https://shop.test'), wire: mkApp.wire));
/// ```
library;

export 'src/testing/cadence_answer.dart';
export 'src/testing/mk_app_wire.dart';
