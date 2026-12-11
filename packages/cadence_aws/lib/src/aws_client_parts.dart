/// The signer, the endpoint and the HTTP client of a client of an AWS service, from the environment.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'aws_credentials.dart';
import 'aws_endpoint.dart';
import 'sig_v4.dart';

/// The parts that each client of an AWS service needs.
typedef AwsClientParts = ({SigV4 signer, Uri endpoint, HttpClient http});

/// Gives the parts of a client of the AWS [service] from the credentials and the region in the [environment].
///
/// The endpoint is `AWS_ENDPOINT_URL_<variable>` or `AWS_ENDPOINT_URL`. If the two are not set, [aws] gives the
/// endpoint of AWS in the region. The HTTP client also trusts the certificates of `AWS_CA_BUNDLE`.
///
/// If a variable is missing or the bundle cannot be read, gives a `Fail` with each issue. This function does not throw.
Checked<AwsClientParts> awsClientParts(
  Map<String, String> environment, {
  required String service,
  required String variable,
  required Uri Function(String region) aws,
}) {
  final credentials = AwsCredentials.fromEnvironment(environment: environment);
  final region = AwsCredentials.regionFromEnvironment(environment: environment);
  final http = AwsEndpoint.httpClient(environment);
  switch ((credentials, region, http)) {
    case (Pass(value: final keys), Pass(value: final name), Pass(value: final client)):
      final endpoint = AwsEndpoint.of(environment, variable) ?? aws(name);
      return Pass((signer: SigV4(keys, region: name, service: service), endpoint: endpoint, http: client));
    case _:
      final issues = [...?credentials.issuesOrNull, ...?region.issuesOrNull, ...?http.issuesOrNull];
      // This case runs only after a `Fail`, so the list is not empty.
      // ignore: avoid-unsafe-collection-methods
      return Fail(Issues.of(issues.first, rest: issues.skip(1)));
  }
}
