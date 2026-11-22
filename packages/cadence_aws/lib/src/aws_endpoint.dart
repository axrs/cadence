/// The endpoint and the HTTP client of an AWS service, from the environment.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

/// Reads the endpoint and the trusted certificates of the AWS SDK variables.
///
/// A local AWS server, for example the AWS Emulator, sets these variables:
///
/// - `AWS_ENDPOINT_URL_<SERVICE>`, for example `AWS_ENDPOINT_URL_S3`: the endpoint of one service.
/// - `AWS_ENDPOINT_URL`: the endpoint of each service that has no endpoint of its own.
/// - `AWS_CA_BUNDLE`: a PEM file with more certificates to trust, for a server with its own certificate authority.
abstract final class AwsEndpoint {
  /// Gives the endpoint of the service [service] in the [environment], or `null` for the endpoint of AWS.
  ///
  /// The [service] is the part of the variable name after `AWS_ENDPOINT_URL_`, for example `DYNAMODB`.
  static Uri? of(String service, Map<String, String> environment) {
    for (final name in ['AWS_ENDPOINT_URL_$service', 'AWS_ENDPOINT_URL']) {
      if (environment[name] case final url? when url.isNotEmpty) return Uri.parse(url);
    }
    return null;
  }

  /// Gives an HTTP client that also trusts the certificates of `AWS_CA_BUNDLE` in the [environment].
  ///
  /// If the variable is not set, the client trusts the certificates of the system only. If the file cannot be read,
  /// gives a `Fail` with `Unavailable` at `/environment/AWS_CA_BUNDLE`. This method does not throw.
  static Checked<HttpClient> httpClient(Map<String, String> environment) {
    final bundle = environment['AWS_CA_BUNDLE'];
    if (bundle == null || bundle.isEmpty) return Pass(HttpClient());
    try {
      return Pass(HttpClient(context: SecurityContext()..setTrustedCertificates(bundle)));
    } on Object catch (error) {
      return Fail(
        Issues.single(
          const Unavailable(),
          at: IssuePath.root / 'environment' / 'AWS_CA_BUNDLE',
          hint: Because('The file $bundle cannot be read as PEM certificates ($error).'),
        ),
      );
    }
  }
}
