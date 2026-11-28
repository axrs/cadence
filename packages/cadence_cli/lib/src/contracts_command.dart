/// The command `cadence contracts`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' show JsonSchemaWriter, descriptionOf;
import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'cddl.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

/// A contract of a service: a schema description with a name, and each place that uses it.
final class ContractUse {
  /// Makes the contract [description] with its [uses].
  const ContractUse(this.description, this.uses);

  /// The description of the contract, from the first version that has it.
  final SchemaDescription description;

  /// Each place that uses the contract, for example `v1 GetProduct 200` or `v1 event`.
  final List<String> uses;
}

/// Gives each contract of the contract [snapshots], by name, in the sequence of the names.
///
/// A contract is a schema description with a name that is not a `Lazy` rule. It is the request of an endpoint, a
/// body with a name, or an event. The [snapshots] are by the name of the version.
Map<String, ContractUse> contractUses(Map<String, Map<String, Object?>> snapshots) {
  final found = <String, (SchemaDescription, List<String>)>{};
  void visit(SchemaDescription description, String use) {
    if (description.name case final name? when description.type != 'ref') {
      final (_, uses) = found[name] ??= (description, []);
      if (!uses.contains(use)) uses.add(use);
    }
    for (final child in description.children.values) {
      visit(child, use);
    }
  }

  for (final MapEntry(key: version, value: snapshot) in snapshots.entries) {
    for (final MapEntry(key: name, value: endpoint) in snapshot.entries) {
      if (name == '@events') {
        for (final event in (endpoint! as Map<String, Object?>).values) {
          visit(descriptionOf(event), 'v$version event');
        }
        continue;
      }
      if (name.startsWith('@')) continue;
      final map = endpoint! as Map<String, Object?>;
      visit(descriptionOf(map['incoming']), 'v$version $name request');
      for (final MapEntry(key: status, value: response) in (map['responses']! as Map<String, Object?>).entries) {
        if ((response! as Map)['body'] case final body?) visit(descriptionOf(body), 'v$version $name $status');
      }
    }
  }
  final names = found.keys.toList()..sort();
  return {
    for (final name in names) name: ContractUse(found[name]!.$1, List.unmodifiable(found[name]!.$2)),
  };
}

/// Runs `cadence contracts` for the [config] of the service in [directory], and gives the exit code.
///
/// The command builds the app with the tooling root, and finds the contracts in the contract snapshot of each known
/// version (see [contractUses]).
///
/// - If [name] is `null`, writes the name of each contract and the places that use it.
/// - If [name] is not `null`, writes the full contract: the places that use it, its JSON Schema and its CDDL.
///
/// The exit code is:
///
/// - [exitOk] if the command wrote the contracts.
/// - [exitProblem] if the build has issues, the runner gives no result, or there is no contract [name].
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> contracts(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  String? name,
}) async {
  final (export, code) = await runExport(config, 'contracts', directory: directory, runner: runner, err: err);
  if (export == null) return code;
  final all = contractUses(export.versions);
  if (name == null) {
    final width = all.keys.fold(0, (width, name) => name.length > width ? name.length : width);
    for (final MapEntry(key: name, value: contract) in all.entries) {
      out.writeln('${name.padRight(width)}  ${contract.uses.join(', ')}');
    }
    return exitOk;
  }
  final contract = all[name];
  if (contract == null) {
    err.writeln('The app has no contract $name. The contracts are: ${all.keys.join(', ')}.');
    return exitProblem;
  }
  final cddl = CddlWriter()..rule(contract.description);
  out
    ..writeln('$name (${contract.description.type})')
    ..writeln()
    ..writeln('Used by:')
    ..writeln([for (final use in contract.uses) '  - $use'].join('\n'))
    ..writeln()
    ..writeln('JSON Schema:')
    ..writeln(const JsonEncoder.withIndent('  ').convert(JsonSchemaWriter().document(contract.description)))
    ..writeln()
    ..writeln('CDDL:')
    ..write(cddl.text);
  return exitOk;
}
