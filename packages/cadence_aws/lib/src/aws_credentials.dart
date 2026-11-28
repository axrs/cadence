/// The credentials of AWS, from the environment.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

/// The credentials that sign the requests to AWS.
///
/// The keys come from the environment of the process. Profiles and SSO are not supported.
final class AwsCredentials {
  /// Makes the credentials from the keys.
  const AwsCredentials({required this.accessKeyId, required this.secretAccessKey, this.sessionToken});

  /// Reads the credentials from the [environment]. The default is the environment of the process.
  ///
  /// The variables are `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and, for temporary credentials,
  /// `AWS_SESSION_TOKEN`. AWS Lambda sets all three. If a required variable is missing or empty, the result is a
  /// `Fail` with one `Required` issue for each missing variable. This method does not throw.
  static Checked<AwsCredentials> fromEnvironment([Map<String, String>? environment]) {
    final values = environment ?? Platform.environment;
    String? read(String name) => switch (values[name]) {
      final value? when value.isNotEmpty => value,
      _ => null,
    };
    final id = read('AWS_ACCESS_KEY_ID');
    final secret = read('AWS_SECRET_ACCESS_KEY');
    final issues = [
      if (id == null) Issue(const Required(), at: IssuePath.root / 'AWS_ACCESS_KEY_ID'),
      if (secret == null) Issue(const Required(), at: IssuePath.root / 'AWS_SECRET_ACCESS_KEY'),
    ];
    if (id == null || secret == null) return Fail(Issues.of(issues.first, rest: issues.skip(1)));
    return Pass(AwsCredentials(accessKeyId: id, secretAccessKey: secret, sessionToken: read('AWS_SESSION_TOKEN')));
  }

  /// Reads the region from the [environment]: `AWS_REGION`, else `AWS_DEFAULT_REGION`.
  ///
  /// If the two variables are missing, the result is a `Fail` with `Required`. This method does not throw.
  static Checked<String> regionFromEnvironment([Map<String, String>? environment]) {
    final values = environment ?? Platform.environment;
    for (final name in const ['AWS_REGION', 'AWS_DEFAULT_REGION']) {
      if (values[name] case final region? when region.isNotEmpty) return Pass(region);
    }
    return Fail(Issues.single(const Required(), at: IssuePath.root / 'AWS_REGION'));
  }

  /// The id of the access key, for example `AKIDEXAMPLE`.
  final String accessKeyId;

  /// The secret key. Do not write it to a log.
  final String secretAccessKey;

  /// The session token of temporary credentials, or `null` for long-term credentials.
  final String? sessionToken;

  /// Shows the id of the key only. The secret and the token do not go into the text.
  @override
  String toString() => 'AwsCredentials($accessKeyId)';
}
