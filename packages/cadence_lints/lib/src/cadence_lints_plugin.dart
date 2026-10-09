/// The plugin of the analysis server that gives the rules of cadence.
library;

import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

import 'avoid_null_assertion_in_handler.dart';
import 'avoid_throw_in_handler.dart';
import 'prefer_checked_store.dart';

/// The plugin of `cadence_lints`.
///
/// Each rule is a warning rule, so it is on when the plugin is on. To turn a rule off, set it to `false` in the
/// `diagnostics` of the plugin in `analysis_options.yaml`.
final class CadenceLintsPlugin extends Plugin {
  @override
  String get name => 'cadence_lints';

  @override
  void register(PluginRegistry registry) {
    registry
      ..registerWarningRule(AvoidThrowInHandler())
      ..registerWarningRule(AvoidNullAssertionInHandler())
      ..registerWarningRule(PreferCheckedStore());
  }
}
