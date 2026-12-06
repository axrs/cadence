/// Small clients of Amazon EventBridge and Amazon SNS, for the publishers of events.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'aws_credentials.dart';
import 'aws_endpoint.dart';
import 'aws_json_client.dart';
import 'sig_v4.dart';

/// Gives the signer, the endpoint and the HTTP client of the AWS [service] from the [environment].
///
/// The endpoint is `AWS_ENDPOINT_URL_<variable>` or `AWS_ENDPOINT_URL`, else `https://<host>.<region>.amazonaws.com/`.
Checked<(SigV4, Uri, HttpClient)> _fromEnvironment(
  Map<String, String> environment, {
  required String service,
  required String variable,
  required String host,
}) {
  final credentials = AwsCredentials.fromEnvironment(environment: environment);
  final region = AwsCredentials.regionFromEnvironment(environment: environment);
  final http = AwsEndpoint.httpClient(environment);
  switch ((credentials, region, http)) {
    case (Pass(value: final keys), Pass(value: final name), Pass(value: final client)):
      final endpoint = AwsEndpoint.of(environment, variable) ?? Uri.parse('https://$host.$name.amazonaws.com/');
      return Pass((SigV4(keys, region: name, service: service), endpoint, client));
    case _:
      final issues = [...?credentials.issuesOrNull, ...?region.issuesOrNull, ...?http.issuesOrNull];
      // This case runs only after a `Fail`, so the list is not empty.
      // ignore: avoid-unsafe-collection-methods
      return Fail(Issues.of(issues.first, rest: issues.skip(1)));
  }
}

/// Calls the EventBridge API. It is not an SDK: it has only the operations that cadence uses.
///
/// Each call gives a `Fail` with `UpstreamFailed('events')` for each error of the API, and does not throw.
final class EventBridgeClient {
  /// Makes a client that signs each call with the [signer] and sends it to the [endpoint].
  ///
  /// The service of the [signer] must be `events`. The default [clock] is the clock of the system.
  EventBridgeClient({required this.signer, required this.endpoint, DateTime Function()? clock, HttpClient? http})
    : _clock = clock ?? DateTime.now,
      _http = http ?? HttpClient();

  /// Makes a client from the credentials and the region in the [environment].
  ///
  /// The endpoint is `AWS_ENDPOINT_URL_EVENTBRIDGE` or `AWS_ENDPOINT_URL`, else
  /// `https://events.<region>.amazonaws.com/`. If a variable is missing, the result is a `Fail` with each issue.
  static Checked<EventBridgeClient> fromEnvironment({Map<String, String>? environment}) => _fromEnvironment(
    environment ?? Platform.environment,
    service: 'events',
    variable: 'EVENTBRIDGE',
    host: 'events',
  ).map((parts) => EventBridgeClient(signer: parts.$1, endpoint: parts.$2, http: parts.$3));

  /// The signer of each call.
  final SigV4 signer;

  /// The address of the API, for example `https://events.eu-west-1.amazonaws.com/`.
  final Uri endpoint;

  final DateTime Function() _clock;
  final HttpClient _http;

  /// Calls the [operation], for example `PutEvents`, with the [input], and gives the output.
  ///
  /// If the call fails, gives a `Fail` with the issue of the service.
  Future<Checked<Map<String, Object?>>> call(String operation, Map<String, Object?> input) => awsJsonCall(
    service: 'events',
    target: 'AWSEvents',
    operation: operation,
    input: input,
    signer: signer,
    endpoint: endpoint,
    clock: _clock,
    http: _http,
  );

  /// Closes the HTTP client. Do not call the client after this.
  void close() => _http.close(force: true);
}

/// Calls the SNS API with the Query protocol. It is not an SDK: it has only the operations that cadence uses.
///
/// Each call gives a `Fail` with `UpstreamFailed('sns')` for each error of the API, and does not throw.
final class SnsClient {
  /// Makes a client that signs each call with the [signer] and sends it to the [endpoint].
  ///
  /// The service of the [signer] must be `sns`. The default [clock] is the clock of the system.
  SnsClient({required this.signer, required this.endpoint, DateTime Function()? clock, HttpClient? http})
    : _clock = clock ?? DateTime.now,
      _http = http ?? HttpClient();

  /// Makes a client from the credentials and the region in the [environment].
  ///
  /// The endpoint is `AWS_ENDPOINT_URL_SNS` or `AWS_ENDPOINT_URL`, else `https://sns.<region>.amazonaws.com/`. If a
  /// variable is missing, the result is a `Fail` with each issue.
  static Checked<SnsClient> fromEnvironment({Map<String, String>? environment}) =>
      _fromEnvironment(environment ?? Platform.environment, service: 'sns', variable: 'SNS', host: 'sns').map(
        (parts) => SnsClient(signer: parts.$1, endpoint: parts.$2, http: parts.$3),
      );

  /// The signer of each call.
  final SigV4 signer;

  /// The address of the API, for example `https://sns.eu-west-1.amazonaws.com/`.
  final Uri endpoint;

  final DateTime Function() _clock;
  final HttpClient _http;

  /// Calls the [action], for example `Publish`, with the [parameters], and gives the XML text of the response.
  ///
  /// The client adds `Action` and `Version`. A key of a member of a list or a map has the form of the Query
  /// protocol, for example `MessageAttributes.entry.1.Name`.
  ///
  /// If the call fails, gives a `Fail` with the issue of the service.
  Future<Checked<String>> call(String action, Map<String, String> parameters) async {
    final body = utf8.encode(
      Uri(queryParameters: {'Action': action, 'Version': '2010-03-31', ...parameters}).query,
    );
    final headers = {'content-type': 'application/x-www-form-urlencoded; charset=utf-8'};
    try {
      final (status, text) = await postSigned(
        signer,
        _http,
        endpoint: endpoint,
        at: _clock(),
        headers: headers,
        body: body,
      );
      return _resultOf(status, text);
    } on Object catch (error) {
      return Fail(Issues.single(UpstreamFailed('sns', cause: error)));
    }
  }

  /// Gives the [text] of a response with the [status] `200`, else a `Fail` with the code and the message of the error.
  static Checked<String> _resultOf(int status, String text) {
    if (status == 200) return Pass(text);
    return Fail(
      Issues.single(
        UpstreamFailed(
          'sns',
          cause: '${xmlText('Code', text) ?? ''}: ${xmlText('Message', text) ?? text}',
          upstreamStatus: status,
        ),
      ),
    );
  }

  /// Closes the HTTP client. Do not call the client after this.
  void close() => _http.close(force: true);

  /// Gives the text of the first element [name] of the [xml], or `null`. The text must have no other elements.
  static String? xmlText(String name, String xml) => (_elements[name] ?? _element(name)).firstMatch(xml)?.group(1);

  /// The patterns of the elements that an error of SNS has. The client makes each pattern one time.
  static final _elements = {
    for (final name in const ['Code', 'Message']) name: _element(name),
  };

  static RegExp _element(String name) => .new('<$name>([^<]*)</$name>');
}
