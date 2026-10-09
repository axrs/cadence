/// The lint rules of cadence. The analysis server loads them from `main.dart`.
///
/// Use this library to run a rule on a resolved unit, for example in a test or in `cadence check`.
library;

export 'src/avoid_null_assertion_in_handler.dart' show AvoidNullAssertionInHandler;
export 'src/avoid_throw_in_handler.dart' show AvoidThrowInHandler;
export 'src/cadence_lints_plugin.dart' show CadenceLintsPlugin;
export 'src/contract_conversion.dart' show SourceChange, convertRequestContract;
export 'src/convert_to_annotations.dart' show ConvertToAnnotations;
export 'src/prefer_checked_store.dart' show PreferCheckedStore;
export 'src/prefer_generated_contracts.dart' show PreferGeneratedContracts;
export 'src/rules_must_be_const.dart' show RulesMustBeConst;
export 'src/unsafe_methods_declare_idempotency.dart' show UnsafeMethodsDeclareIdempotency;
