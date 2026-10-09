/// The plugin of the analysis server that gives the rules of cadence.
library;

import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

import 'avoid_null_assertion_in_handler.dart';
import 'avoid_throw_in_handler.dart';
import 'prefer_checked_store.dart';
import 'rules_must_be_const.dart';

/// The plugin of `cadence_lints`.
///
/// The plugin registers each rule as a warning rule, so each rule is on when the plugin is on. The severity of
/// `rules_must_be_const` is an error, and the severity of each other rule is a warning. To turn a rule off, set it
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
      ..registerWarningRule(RulesMustBeConst());
  }
}
