/// AWS Secrets Manager: a small client, and a source of the configuration of an app.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'aws_credentials.dart';
import 'aws_endpoint.dart';
import 'aws_json_client.dart';
import 'sig_v4.dart';

/// Calls the Secrets Manager API. It is not an SDK: it has only the operations that cadence uses.
///
/// Each method gives a `Fail` with `UpstreamFailed('secretsmanager')` for each error of the API, and does not throw.
final class SecretsManagerClient {
  /// Makes a client that signs each call with the [signer] and sends it to the [endpoint].
  ///
  /// The service of the [signer] must be `secretsmanager`. The default [clock] is the clock of the system.
  SecretsManagerClient({required this.signer, required this.endpoint, DateTime Function()? clock, HttpClient? http})
    : _clock = clock ?? DateTime.now,
      _http = http ?? HttpClient();

  /// Makes a client from the credentials and the region in the [environment].
  ///
  /// The endpoint is `AWS_ENDPOINT_URL_SECRETS_MANAGER` or `AWS_ENDPOINT_URL`, else
  /// `https://secretsmanager.<region>.amazonaws.com/`. On AWS Lambda, the environment has the credentials of the role
  /// of the function. If a variable is missing, the result is a `Fail` with each issue.
  static Checked<SecretsManagerClient> fromEnvironment({Map<String, String>? environment}) {
    final values = environment ?? Platform.environment;
    final credentials = AwsCredentials.fromEnvironment(environment: values);
    final region = AwsCredentials.regionFromEnvironment(environment: values);
    final http = AwsEndpoint.httpClient(values);
    switch ((credentials, region, http)) {
      case (Pass(value: final keys), Pass(value: final name), Pass(value: final client)):
        return Pass(
          SecretsManagerClient(
            signer: SigV4(keys, region: name, service: 'secretsmanager'),
            endpoint:
                AwsEndpoint.of(values, 'SECRETS_MANAGER') ?? Uri.parse('https://secretsmanager.$name.amazonaws.com/'),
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

  /// The address of the API, for example `https://secretsmanager.eu-west-1.amazonaws.com/`.
  final Uri endpoint;

  final DateTime Function() _clock;
  final HttpClient _http;

  /// Calls the [operation], for example `GetSecretValue`, with the [input], and gives the output.
  ///
  /// If the call fails, gives a `Fail` with the issue of the service.
  Future<Checked<Map<String, Object?>>> call(String operation, Map<String, Object?> input) => awsJsonCall(
    service: 'secretsmanager',
    target: 'secretsmanager',
    operation: operation,
    input: input,
    signer: signer,
    endpoint: endpoint,
    clock: _clock,
    http: _http,
  );

  /// Gives the text of the secret [secretId], a name or an ARN, in the [versionStage].
  ///
  /// The default stage is `AWSCURRENT`. A secret that has binary data and no text gives a `Fail` with
  /// `UpstreamFailed`.
  Future<Checked<Secret<String>>> secretText(String secretId, {String versionStage = 'AWSCURRENT'}) async =>
      switch (await call('GetSecretValue', {'SecretId': secretId, 'VersionStage': versionStage})) {
        Pass(value: {'SecretString': final String text}) => Pass(Secret(text)),
        Pass() => Fail(
          Issues.single(UpstreamFailed('secretsmanager', cause: 'The secret $secretId has no text. Store it as text.')),
        ),
        Fail(:final issues) => Fail(issues),
      };
}

/// A source of the configuration from one secret of AWS Secrets Manager.
///
/// - A secret that is a JSON object gives one variable for each key, for example `{"DATABASE_PASSWORD": "..."}`.
///   A number or a `bool` gives its text. A list or an object gives its JSON text.
/// - Another secret gives one variable with the name [variable]. If [variable] is `null`, the result is a `Fail`.
///
/// The source reads the secret one time, when `loadConfig` reads it. A rotated secret applies at the next start, or
/// at the next cold start of AWS Lambda. Secrets Manager keeps the previous version valid during a rotation.
///
/// If you give no [client], the source makes one from the [environment], or from the environment of the process. On
/// AWS Lambda, the role of the function must allow `secretsmanager:GetSecretValue` on the secret.
final class SecretsManagerSource implements ConfigSource {
  /// Makes the source of the secret [secretId], a name or an ARN.
  const SecretsManagerSource(this.secretId, {this.client, this.environment, this.variable});

  /// The name or the ARN of the secret.
  final String secretId;

  /// The client, or `null` to make one from the [environment].
  final SecretsManagerClient? client;

  /// The environment of the client, or `null` for the environment of the process.
  final Map<String, String>? environment;

  /// The name of the variable of a secret that is not a JSON object, or `null`.
  final String? variable;

  @override
  String get name => 'AWS Secrets Manager $secretId';

  @override
  Future<Checked<Map<String, String>>> read() async {
    final SecretsManagerClient api;
    switch (client != null ? Pass(client!) : SecretsManagerClient.fromEnvironment(environment: environment)) {
      case Pass(:final value):
        api = value;
      case Fail(:final issues):
        return Fail(issues);
    }
    return switch (await api.secretText(secretId)) {
      Pass(value: Secret(value: final text)) => _variables(text),
      Fail(:final issues) => Fail(issues),
    };
  }

  Checked<Map<String, String>> _variables(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return _single(text);
    }
    if (decoded is! Map<String, Object?>) return _single(text);
    return Pass({
      for (final MapEntry(:key, :value) in decoded.entries)
        key: switch (value) {
          final String text => text,
          num() || bool() || null => '${value ?? 'null'}',
          _ => jsonEncode(value),
        },
    });
  }

  Checked<Map<String, String>> _single(String text) => switch (variable) {
    final name? => Pass({name: text}),
    null => Fail(
      Issues.single(
        UpstreamFailed('secretsmanager', cause: 'The secret $secretId is not a JSON object.'),
        hint: const Because('Give the name of the variable to SecretsManagerSource(variable:).'),
      ),
    ),
  };
}
