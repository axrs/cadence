/// The plugin of the analysis server that gives the rules of cadence.
library;

import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

import 'avoid_null_assertion_in_handler.dart';
import 'avoid_throw_in_handler.dart';
import 'convert_to_annotations.dart';
import 'prefer_checked_store.dart';
import 'prefer_generated_contracts.dart';
import 'rules_must_be_const.dart';
import 'unsafe_methods_declare_idempotency.dart';

/// The plugin of `cadence_lints`.
///
/// The plugin registers each rule as a warning rule, so each rule is on when the plugin is on. The severity of
/// `rules_must_be_const` and `unsafe_methods_declare_idempotency` is an error. The severity of
/// `prefer_generated_contracts` is info, and it has the quick fix `ConvertToAnnotations`. The severity of each other
/// rule is a warning. To turn a rule off, set it
/// to `false` in the `diagnostics` of the plugin in `analysis_options.yaml`.
final class CadenceLintsPlugin extends Plugin {
  @override
  String get name => 'cadence_lints';

  @override
  void register(PluginRegistry registry) {
    registry
      ..registerWarningRule(AvoidThrowInHandler())
      ..registerWarningRule(AvoidNullAssertionInHandler())
      ..registerWarningRule(PreferCheckedStore())
      ..registerWarningRule(RulesMustBeConst())
      ..registerWarningRule(UnsafeMethodsDeclareIdempotency())
      ..registerWarningRule(PreferGeneratedContracts())
      ..registerFixForRule(PreferGeneratedContracts.code, ConvertToAnnotations.new);
  }
}
