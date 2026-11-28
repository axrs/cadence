/// The sources of the configuration of an app, and the load of the configuration at the start.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Gives the variables of a configuration, for example the environment or a store of secrets.
///
/// Implement [read] for another store. `cadence_aws` has sources for AWS Secrets Manager and SSM Parameter Store.
abstract interface class ConfigSource {
  /// A source of fixed [values], for example the values of a test.
  const factory ConfigSource.fixed(Map<String, String> values, {String name}) = _FixedSource;

  /// A source of the variables of an [environment], for example `Platform.environment`.
  ///
  /// If you give a [prefix], the source gives only the variables that start with it, and removes it from the name.
  /// With the prefix `SHOP_`, the variable `SHOP_PORT` gives `PORT`.
  const factory ConfigSource.environment(Map<String, String> environment, {String prefix}) = _EnvironmentSource;

  /// The name of the source in a message, for example `environment`.
  String get name;

  /// Reads the variables. If the source cannot read them, gives a `Fail`. This method does not throw.
  Future<Checked<Map<String, String>>> read();
}

/// Reads the configuration with the [contract] from the [sources], one time.
///
/// The method reads the sources at the same time. A variable of a later source replaces the same variable of an
/// earlier source. Thus give the environment first, and a store of secrets after it.
///
/// - If a source fails, the result is a `Fail` with the issues of each source that failed. The contract does not
///   examine the variables, because a missing source gives a missing variable.
/// - Else the result is the result of the contract: the configuration, or a `Fail` with every bad variable.
///
/// Read the configuration before `App.build`. On AWS Lambda, read it in `init`, so that a `Fail` goes to
/// `/init/error`. This method does not throw.
Future<Checked<T>> loadConfig<T>(ConfigContract<T> contract, {required List<ConfigSource> sources}) async {
  final read = await Future.wait([for (final source in sources) _read(source)]);
  final failed = [
    for (final result in read)
      if (result case Fail(:final issues)) ...issues,
  ];
  if (failed.isNotEmpty) return Fail(Issues.of(failed.first, rest: failed.skip(1)));
  return contract.parse({
    for (final result in read) ...?result.valueOrNull,
  });
}

/// Reads the [source]. A source that throws gives a `Fail` with `Unexpected`.
Future<Checked<Map<String, String>>> _read(ConfigSource source) async {
  try {
    return await source.read();
  } on Object catch (error, stackTrace) {
    return Fail(
      Issues.single(
        Unexpected(error, stackTrace),
        at: IssuePath.root / 'config',
        hint: Because('The source ${source.name} failed.'),
      ),
    );
  }
}

final class _FixedSource implements ConfigSource {
  const _FixedSource(this.values, {this.name = 'fixed values'});

  final Map<String, String> values;

  @override
  final String name;

  @override
  Future<Checked<Map<String, String>>> read() async => Pass(values);
}

final class _EnvironmentSource implements ConfigSource {
  const _EnvironmentSource(this.environment, {this.prefix = ''});

  final Map<String, String> environment;
  final String prefix;

  @override
  String get name => prefix.isEmpty ? 'environment' : 'environment $prefix*';

  @override
  Future<Checked<Map<String, String>>> read() async => Pass({
    for (final MapEntry(:key, :value) in environment.entries)
      if (key.startsWith(prefix)) key.substring(prefix.length): value,
  });
}
