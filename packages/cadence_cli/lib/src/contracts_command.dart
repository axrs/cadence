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
  final found = _ContractFinder();
  for (final MapEntry(key: version, value: snapshot) in snapshots.entries) {
    for (final MapEntry(key: name, value: endpoint) in snapshot.entries) {
      found.endpoint('v$version', name, endpoint! as Map<String, Object?>);
    }
  }
  return found.uses();
}

/// Finds each named contract of the snapshots, and the places that use it.
final class _ContractFinder {
  /// The description and the uses of each contract, by its name.
  final _found = <String, (SchemaDescription, List<String>)>{};

  /// Visits the contracts of the [endpoint] with the [name], in the [version].
  ///
  /// The entry `@events` holds the events. The other entries that start with `@` are not endpoints.
  void endpoint(String version, String name, Map<String, Object?> endpoint) {
    if (name == '@events') {
      for (final event in endpoint.values) {
        _visit('$version event', descriptionOf(event));
      }
      return;
    }
    if (name.startsWith('@')) return;
    _visit('$version $name request', descriptionOf(endpoint['incoming']));
    for (final MapEntry(key: status, value: response) in (endpoint['responses']! as Map<String, Object?>).entries) {
      if ((response! as Map)['body'] case final body?) _visit('$version $name $status', descriptionOf(body));
    }
  }

  /// Records the [use] of the [description] and of each of its children that has a name.
  void _visit(String use, SchemaDescription description) {
    if (description.name case final name? when description.type != 'ref') {
      final (_, uses) = _found[name] ??= (description, []);
      if (!uses.contains(use)) uses.add(use);
    }
    for (final child in description.children.values) {
      _visit(use, child);
    }
  }

  /// Gives the contracts that this finder found, sorted by name.
  Map<String, ContractUse> uses() {
    final found = _found.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    return {
      for (final MapEntry(key: name, value: (contract, uses)) in found)
        name: ContractUse(contract, List.unmodifiable(uses)),
    };
  }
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
    _writeList(out, all);
    return exitOk;
  }
  final contract = all[name];
  if (contract == null) {
    err.writeln('The app has no contract $name. The contracts are: ${all.keys.join(', ')}.');
    return exitProblem;
  }
  _writeContract(out, name, contract);
  return exitOk;
}

/// Writes each contract of [all] with its uses, one contract on each line.
void _writeList(StringSink out, Map<String, ContractUse> all) {
  final width = all.keys.fold(0, (width, name) => name.length > width ? name.length : width);
  for (final MapEntry(key: name, value: contract) in all.entries) {
    out.writeln('${name.padRight(width)}  ${contract.uses.join(', ')}');
  }
}

/// Writes the [contract] with the [name]: its uses, its JSON Schema and its CDDL.
void _writeContract(StringSink out, String name, ContractUse contract) {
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
}
