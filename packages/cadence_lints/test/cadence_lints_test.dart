import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/syntactic_entity.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/error/error.dart';
import 'package:cadence_lints/cadence_lints.dart';
import 'package:cadence_lints/main.dart' as entry;
import 'package:test/test.dart';

import 'support/expected_lints.dart';

const _handlers = 'test/fixtures/handlers.dart';
const _stores = 'test/fixtures/stores.dart';

void main() {
  late ResolvedUnitResult handlers;
  late ResolvedUnitResult stores;

  setUpAll(() async {
    handlers = await resolveUnit(_handlers);
    stores = await resolveUnit(_stores);
  });

  test('the fixtures have no errors', () {
    for (final unit in [handlers, stores]) {
      expect(unit.diagnostics.where((d) => d.severity == Severity.error), isEmpty, reason: unit.path);
    }
  });

  void expectFinds(ResolvedUnitResult unit, String path, String rule, List<SyntacticEntity> found) {
    final expected = expectedLines(path, rule);
    expect(expected, isNotEmpty);
    expect(foundLines(unit, found), expected);
  }

  test('avoid_throw_in_handler finds a throw and a rethrow in a handler and in a class with @noThrow', () {
    expectFinds(handlers, _handlers, 'avoid_throw_in_handler', AvoidThrowInHandler.find(handlers.unit));
  });

  test('avoid_null_assertion_in_handler finds a ! in an expression and in a pattern', () {
    expectFinds(
      handlers,
      _handlers,
      'avoid_null_assertion_in_handler',
      AvoidNullAssertionInHandler.find(handlers.unit),
    );
  });

  test('prefer_checked_store finds a public method of a store that does not give a Checked', () {
    expectFinds(stores, _stores, 'prefer_checked_store', PreferCheckedStore.find(stores.unit));
  });

  test('the rules of handlers do not examine stores, and the rule of stores does not examine handlers', () {
    expect(AvoidThrowInHandler.find(stores.unit), isEmpty);
    expect(AvoidNullAssertionInHandler.find(stores.unit), isEmpty);
    expect(PreferCheckedStore.find(handlers.unit), isEmpty);
  });

  test('the plugin registers each rule as a warning rule', () {
    final registry = _FakeRegistry();
    entry.plugin.register(registry);
    expect(entry.plugin.name, 'cadence_lints');
    expect(registry.warnings.map((rule) => rule.name), [
      'avoid_throw_in_handler',
      'avoid_null_assertion_in_handler',
      'prefer_checked_store',
    ]);
    expect(registry.lints, isEmpty);
    for (final rule in registry.warnings.cast<AnalysisRule>()) {
      expect(rule.diagnosticCode.severity, DiagnosticSeverity.WARNING);
    }
  });
}

final class _FakeRegistry implements PluginRegistry {
  final List<AbstractAnalysisRule> warnings = [];
  final List<AbstractAnalysisRule> lints = [];

  @override
  void registerWarningRule(AbstractAnalysisRule rule) => warnings.add(rule);

  @override
  void registerLintRule(AbstractAnalysisRule rule) => lints.add(rule);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
