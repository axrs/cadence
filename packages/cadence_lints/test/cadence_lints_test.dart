import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/syntactic_entity.dart';
import 'package:analyzer/error/error.dart';
import 'package:cadence_lints/cadence_lints.dart';
import 'package:cadence_lints/main.dart' as entry;
import 'package:test/test.dart';

import 'support/expected_lints.dart';

const _handlers = 'test/fixtures/handlers.dart';
const _stores = 'test/fixtures/stores.dart';
const _rules = 'test/fixtures/rules.dart';
const _endpoints = 'test/fixtures/endpoints.dart';
const _contracts = 'test/fixtures/contracts.dart';

void main() {
  late ResolvedUnitResult handlers;
  late ResolvedUnitResult stores;
  late ResolvedUnitResult rules;
  late ResolvedUnitResult endpoints;
  late ResolvedUnitResult contracts;

  setUpAll(() async {
    handlers = await resolveUnit(_handlers);
    stores = await resolveUnit(_stores);
    rules = await resolveUnit(_rules);
    endpoints = await resolveUnit(_endpoints);
    contracts = await resolveUnit(_contracts);
  });

  test('the fixtures have no errors', () {
    for (final unit in [handlers, stores, rules, endpoints, contracts]) {
      expect(unit.diagnostics.where((d) => d.severity == .error), isEmpty, reason: unit.path);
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

  test('rules_must_be_const finds a constructor, a class and a variable of a rule that are not const', () {
    expectFinds(rules, _rules, 'rules_must_be_const', RulesMustBeConst.find(rules.unit));
  });

  test('unsafe_methods_declare_idempotency finds a POST or a PATCH endpoint with no idempotency', () {
    expectFinds(
      endpoints,
      _endpoints,
      'unsafe_methods_declare_idempotency',
      UnsafeMethodsDeclareIdempotency.find(endpoints.unit),
    );
  });

  test('prefer_generated_contracts finds a hand-written contract, also as a dot shorthand', () {
    expectFinds(contracts, _contracts, 'prefer_generated_contracts', PreferGeneratedContracts.find(contracts.unit));
  });

  test('each POST and PATCH endpoint of the example shop declares its idempotency', () async {
    final units = await resolveFolder('../../examples/shop/shop_contracts/lib');
    expect(units.map((unit) => unit.path), contains(endsWith('create_product.dart')));
    for (final unit in units) {
      expect(UnsafeMethodsDeclareIdempotency.find(unit.unit), isEmpty, reason: unit.path);
    }
  });

  test('each rule of cadence_contract is const', () async {
    final units = await resolveFolder('../cadence_contract/lib');
    expect(units.map((unit) => unit.path), contains(endsWith('text_rule.dart')));
    for (final unit in units) {
      expect(RulesMustBeConst.find(unit.unit), isEmpty, reason: unit.path);
    }
  });

  test('the rules of handlers do not examine stores, and the rule of stores does not examine handlers', () {
    expect(AvoidThrowInHandler.find(stores.unit), isEmpty);
    expect(AvoidNullAssertionInHandler.find(stores.unit), isEmpty);
    expect(PreferCheckedStore.find(handlers.unit), isEmpty);
  });

  test('the plugin registers each rule as a warning rule, with its severity', () {
    final registry = _FakeRegistry();
    entry.plugin.register(registry);
    expect(entry.plugin.name, 'cadence_lints');
    expect(registry.warnings.map((rule) => rule.name), [
      'avoid_throw_in_handler',
      'avoid_null_assertion_in_handler',
      'prefer_checked_store',
      'rules_must_be_const',
      'unsafe_methods_declare_idempotency',
      'prefer_generated_contracts',
    ]);
    expect(registry.lints, isEmpty);
    // The test checks only that a fix is there.
    // ignore: prefer-explicit-function-type
    expect(registry.fixes, {'prefer_generated_contracts': isA<Function>()});
    expect(
      {for (final rule in registry.warnings.cast<AnalysisRule>()) rule.name: rule.diagnosticCode.severity},
      {
        'avoid_throw_in_handler': DiagnosticSeverity.WARNING,
        'avoid_null_assertion_in_handler': DiagnosticSeverity.WARNING,
        'prefer_checked_store': DiagnosticSeverity.WARNING,
        'rules_must_be_const': DiagnosticSeverity.ERROR,
        'unsafe_methods_declare_idempotency': DiagnosticSeverity.ERROR,
        'prefer_generated_contracts': DiagnosticSeverity.INFO,
      },
    );
  });
}

final class _FakeRegistry implements PluginRegistry {
  final List<AbstractAnalysisRule> warnings = [];
  final List<AbstractAnalysisRule> lints = [];

  @override
  void registerWarningRule(AbstractAnalysisRule rule) => warnings.add(rule);

  final Map<String, Object> fixes = {};

  @override
  void registerLintRule(AbstractAnalysisRule rule) => lints.add(rule);

  @override
  void registerFixForRule(DiagnosticCode code, Object generator) => fixes[code.lowerCaseName] = generator;

  @override
  // The method of `Object` has this type.
  // ignore: avoid-dynamic
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
