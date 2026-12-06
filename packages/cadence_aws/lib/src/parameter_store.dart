/// AWS Systems Manager Parameter Store: a small client, and a source of the configuration of an app.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'aws_credentials.dart';
import 'aws_endpoint.dart';
import 'aws_json_client.dart';
import 'sig_v4.dart';

/// Calls the API of SSM Parameter Store. It is not an SDK: it has only the operations that cadence uses.
///
/// Each method gives a `Fail` with `UpstreamFailed('ssm')` for each error of the API, and does not throw.
final class ParameterStoreClient {
  /// Makes a client that signs each call with the [signer] and sends it to the [endpoint].
  ///
  /// The service of the [signer] must be `ssm`. The default [clock] is the clock of the system.
  ParameterStoreClient({required this.signer, required this.endpoint, DateTime Function()? clock, HttpClient? http})
    : _clock = clock ?? DateTime.now,
      _http = http ?? HttpClient();

  /// Makes a client from the credentials and the region in the [environment].
  ///
  /// The endpoint is `AWS_ENDPOINT_URL_SSM` or `AWS_ENDPOINT_URL`, else `https://ssm.<region>.amazonaws.com/`. If a
  /// variable is missing, the result is a `Fail` with each issue.
  static Checked<ParameterStoreClient> fromEnvironment({Map<String, String>? environment}) {
    final values = environment ?? Platform.environment;
    final credentials = AwsCredentials.fromEnvironment(environment: values);
    final region = AwsCredentials.regionFromEnvironment(environment: values);
    final http = AwsEndpoint.httpClient(values);
    switch ((credentials, region, http)) {
      case (Pass(value: final keys), Pass(value: final name), Pass(value: final client)):
        return Pass(
          ParameterStoreClient(
            signer: SigV4(keys, region: name, service: 'ssm'),
            endpoint: AwsEndpoint.of(values, 'SSM') ?? Uri.parse('https://ssm.$name.amazonaws.com/'),
            http: client,
          ),
        );
      case _:
        final issues = [...?credentials.issuesOrNull, ...?region.issuesOrNull, ...?http.issuesOrNull];
        // This case runs only after a `Fail`, so the list is not empty.
        // ignore: avoid-unsafe-collection-methods
        return Fail(Issues.of(issues.first, rest: issues.skip(1)));
    }
  }

  /// The signer of each call.
  final SigV4 signer;

  /// The address of the API, for example `https://ssm.eu-west-1.amazonaws.com/`.
  final Uri endpoint;

  final DateTime Function() _clock;
  final HttpClient _http;

  /// Calls the [operation], for example `GetParametersByPath`, with the [input], and gives the output.
  ///
  /// If the call fails, gives a `Fail` with the issue of the service.
  Future<Checked<Map<String, Object?>>> call(String operation, Map<String, Object?> input) => awsJsonCall(
    service: 'ssm',
    target: 'AmazonSSM',
    operation: operation,
    input: input,
    signer: signer,
    endpoint: endpoint,
    clock: _clock,
    http: _http,
  );

  /// Gives the value of each parameter under the [path], for example `/shop/prod/`, with its full name.
  ///
  /// The call decrypts each `SecureString`. If [recursive] is `true`, it also gives the parameters of each path
  /// under the [path]. It reads each page of the result.
  ///
  /// If the call fails, gives a `Fail` with the issue of the service.
  Future<Checked<Map<String, Secret<String>>>> byPath(String path, {bool recursive = false}) async {
    final values = <String, Secret<String>>{};
    String? next;
    do {
      final page = await call('GetParametersByPath', {
        'Path': path,
        'Recursive': recursive,
        'WithDecryption': true,
        'MaxResults': 10,
        'NextToken': ?next,
      });
      switch (page) {
        case Pass(:final value):
          _collect(value, values);
          next = value['NextToken'] as String?;
        case Fail(:final issues):
          return Fail(issues);
      }
    } while (next != null);
    return Pass(values);
  }

  /// Gives the value of each parameter of the [names], with its full name. The call decrypts each `SecureString`.
  ///
  /// If a parameter does not exist, the result is a `Fail` with `UpstreamFailed`, with each missing name.
  Future<Checked<Map<String, Secret<String>>>> byNames(List<String> names) async {
    final values = <String, Secret<String>>{};
    final missing = <String>[];
    // GetParameters reads 10 names at most in one call.
    for (var start = 0; start < names.length; start += 10) {
      final batch = names.sublist(start, (start + 10).clamp(0, names.length));
      switch (await call('GetParameters', {'Names': batch, 'WithDecryption': true})) {
        case Pass(:final value):
          _collect(value, values);
          missing.addAll([...?(value['InvalidParameters'] as List<Object?>?)?.cast<String>()]);
        case Fail(:final issues):
          return Fail(issues);
      }
    }
    if (missing.isEmpty) return Pass(values);
    return Fail(Issues.single(UpstreamFailed('ssm', cause: 'The parameters ${missing.join(', ')} do not exist.')));
  }

  static void _collect(Map<String, Object?> output, Map<String, Secret<String>> values) {
    for (final parameter in (output['Parameters'] as List<Object?>? ?? const []).cast<Map<String, Object?>>()) {
      if (parameter case {'Name': final String name, 'Value': final String value}) values[name] = Secret(value);
    }
  }
}

/// A source of the configuration from SSM Parameter Store.
///
/// - [ParameterStoreSource.path] reads each parameter under a path. The name of a variable is the name of the
///   parameter after the path: `/shop/prod/DATABASE_URL` gives `DATABASE_URL`.
/// - [ParameterStoreSource.names] reads each parameter of a map from the name of a variable to the name of a
///   parameter. A missing parameter fails the source.
///
/// The source reads the parameters one time, when `loadConfig` reads it. A changed parameter applies at the next
/// start. If you give no [client], the source makes one from the [environment], or from the environment of the
/// process. The role must allow `ssm:GetParametersByPath` or `ssm:GetParameters`, and `kms:Decrypt` for a
/// `SecureString`.
final class ParameterStoreSource implements ConfigSource {
  /// Makes the source of each parameter under the [prefix], for example `/shop/prod/`.
  ///
  /// If [recursive] is `true`, a parameter under a deeper path gives a variable too. Its name keeps the rest of the
  /// path, for example `db/URL`.
  const ParameterStoreSource.path(String this.prefix, {this.recursive = false, this.client, this.environment})
    : parameters = const {};

  /// Makes the source of the [parameters]: a map from the name of a variable to the name of a parameter.
  const ParameterStoreSource.names(this.parameters, {this.client, this.environment}) : prefix = null, recursive = false;

  /// The path of the parameters, or `null` for a source of [parameters].
  final String? prefix;

  /// Whether the source also reads the parameters under a deeper path.
  final bool recursive;

  /// The name of the parameter of each variable, for a source of names.
  final Map<String, String> parameters;

  /// The client, or `null` to make one from the [environment].
  final ParameterStoreClient? client;

  /// The environment of the client, or `null` for the environment of the process.
  final Map<String, String>? environment;

  @override
  String get name => 'SSM Parameter Store ${prefix ?? parameters.values.join(', ')}';

  @override
  Future<Checked<Map<String, String>>> read() async {
    final ParameterStoreClient api;
    switch (client != null ? Pass(client!) : ParameterStoreClient.fromEnvironment(environment: environment)) {
      case Pass(:final value):
        api = value;
      case Fail(:final issues):
        return Fail(issues);
    }
    if (prefix case final path?) return _byPath(api, path);
    return (await api.byNames([...parameters.values.toSet()])).map(
      (value) => {
        for (final MapEntry(key: variable, value: parameter) in parameters.entries) variable: value[parameter]!.value,
      },
    );
  }

  /// Reads each parameter under the [path], and gives its value by its name after the [path].
  Future<Checked<Map<String, String>>> _byPath(ParameterStoreClient api, String path) async {
    final start = path.endsWith('/') ? path.length : path.length + 1;
    return (await api.byPath(path, recursive: recursive)).map(
      (value) => {
        for (final MapEntry(:key, value: Secret(:value)) in value.entries) key.substring(start): value,
      },
    );
  }
}
