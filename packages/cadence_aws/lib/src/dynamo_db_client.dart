/// A small client of the DynamoDB API, signed with `SigV4`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart' show UnitOfWork;
import 'package:cadence_contract/cadence_contract.dart';

import 'aws_credentials.dart';
import 'aws_endpoint.dart';
import 'sig_v4.dart';

/// Calls the operations of the DynamoDB API over HTTP. The client does not use an AWS SDK.
///
/// Keep one client in the root of the app. It holds a pool of connections. Do not put it in the request
/// dependencies: a store of a request writes through the batch of its work.
final class DynamoDbClient {
  /// Makes a client that signs each call with the [signer] and sends it to the [endpoint].
  ///
  /// The service of the [signer] must be `dynamodb`. The default [clock] is the clock of the system.
  DynamoDbClient({required this.signer, required this.endpoint, DateTime Function()? clock, HttpClient? http})
    : _clock = clock ?? DateTime.now,
      _http = http ?? HttpClient();

  /// Makes a client from the credentials and the region in the [environment].
  ///
  /// The endpoint is `AWS_ENDPOINT_URL_DYNAMODB` or `AWS_ENDPOINT_URL`, else
  /// `https://dynamodb.<region>.amazonaws.com/`. Thus a test can use the AWS Emulator. The client also trusts the
  /// certificates of `AWS_CA_BUNDLE` (see [AwsEndpoint]). If a variable is missing or the bundle cannot be read, the
  /// result is a `Fail` with each issue.
  static Checked<DynamoDbClient> fromEnvironment({Map<String, String>? environment}) {
    final values = environment ?? Platform.environment;
    final credentials = AwsCredentials.fromEnvironment(environment: values);
    final region = AwsCredentials.regionFromEnvironment(environment: values);
    final http = AwsEndpoint.httpClient(values);
    switch ((credentials, region, http)) {
      case (Pass(value: final keys), Pass(value: final name), Pass(value: final client)):
        return Pass(
          DynamoDbClient(
            signer: SigV4(keys, region: name, service: 'dynamodb'),
            endpoint: AwsEndpoint.of(values, 'DYNAMODB') ?? Uri.parse('https://dynamodb.$name.amazonaws.com/'),
            http: client,
          ),
        );
      case _:
        final issues = [...?credentials.issuesOrNull, ...?region.issuesOrNull, ...?http.issuesOrNull];
        return Fail(Issues.of(issues.first, rest: issues.skip(1)));
    }
  }

  /// The signer of each call.
  final SigV4 signer;

  /// The address of the API, for example `https://dynamodb.eu-west-1.amazonaws.com/`.
  final Uri endpoint;

  final DateTime Function() _clock;
  final HttpClient _http;

  /// Calls the [operation], for example `PutItem`, with the [input], and gives the output.
  ///
  /// The result is a `Fail` for each error of DynamoDB. This method does not throw.
  ///
  /// - A transaction conflict gives `UnitOfWork.concurrentUpdate`. Then the engine runs the request again.
  /// - A failed condition gives `Conflict(reason: 'condition_failed')`.
  /// - Each other error gives `UpstreamFailed('dynamodb')` with the type and the message of the error.
  Future<Checked<Map<String, Object?>>> call(String operation, Map<String, Object?> input) async {
    final body = utf8.encode(jsonEncode(input));
    final headers = {
      'content-type': 'application/x-amz-json-1.0',
      'x-amz-target': 'DynamoDB_20120810.$operation',
    };
    final signed = signer.signHeaders(method: 'POST', url: endpoint, at: _clock(), headers: headers, body: body);
    try {
      final request = await _http.postUrl(endpoint);
      for (final MapEntry(:key, :value) in {...headers, ...signed}.entries) {
        request.headers.set(key, value, preserveHeaderCase: true);
      }
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close();
      final text = await utf8.decodeStream(response);
      final data = text.isEmpty ? const <String, Object?>{} : jsonDecode(text) as Map<String, Object?>;
      if (response.statusCode == 200) return Pass(data);
      return Fail(Issues.single(errorOf(response.statusCode, data)));
    } on Object catch (error) {
      return Fail(Issues.single(UpstreamFailed('dynamodb', cause: error)));
    }
  }

  /// Closes the connections of the client. Do not call [call] after this method.
  void close() => _http.close(force: true);

  /// Gives the issue kind of the error [data] that DynamoDB sent with the [status].
  static IssueKind errorOf(int status, Map<String, Object?> data) {
    final type = '${data['__type'] ?? ''}'.split('#').last;
    final reasons = [
      for (final reason in (data['CancellationReasons'] as List<Object?>?) ?? const [])
        // DynamoDB gives the code `None` for an item with no problem.
        '${(reason as Map<String, Object?>?)?['Code'] ?? 'None'}',
    ];
    if (type == 'TransactionConflictException' ||
        type == 'TransactionInProgressException' ||
        reasons.contains('TransactionConflict')) {
      return UnitOfWork.concurrentUpdate;
    }
    if (type == 'ConditionalCheckFailedException' || reasons.contains('ConditionalCheckFailed')) {
      return const Conflict(reason: 'condition_failed');
    }
    return UpstreamFailed(
      'dynamodb',
      cause: '$type: ${data['message'] ?? data['Message'] ?? ''}',
      upstreamStatus: status,
    );
  }
}

/// Makes a token for `ClientRequestToken`: 32 random hex digits.
String requestToken(Random random) =>
    List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
