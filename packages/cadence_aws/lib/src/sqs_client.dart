/// A small client of the SQS API, with the AWS JSON protocol and SigV4.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'aws_credentials.dart';
import 'aws_endpoint.dart';
import 'sig_v4.dart';

/// One message that [SqsClient.receive] gave.
final class SqsMessage {
  /// Makes the message.
  const SqsMessage({required this.messageId, required this.receiptHandle, required this.body, this.receiveCount});

  /// The id of the message.
  final String messageId;

  /// The handle to delete the message or to change its visibility. It is good for this receive only.
  final String receiptHandle;

  /// The body of the message.
  final String body;

  /// The number of receives of the message, from `ApproximateReceiveCount`, or `null`.
  final int? receiveCount;
}

/// Calls the SQS API with the AWS JSON protocol. It is not an SDK: it has only the operations that cadence uses.
///
/// Each method gives a `Fail` with `UpstreamFailed('sqs')` for each error of SQS, with the type of the error, and
/// does not throw.
final class SqsClient {
  /// Makes a client that signs each call with the [signer] and sends it to the [endpoint].
  ///
  /// The service of the [signer] must be `sqs`. The default [clock] is the clock of the system.
  SqsClient({required this.signer, required this.endpoint, DateTime Function()? clock, HttpClient? http})
    : _clock = clock ?? DateTime.now,
      _http = http ?? HttpClient();

  /// Makes a client from the credentials and the region in the [environment].
  ///
  /// The endpoint is `AWS_ENDPOINT_URL_SQS` or `AWS_ENDPOINT_URL`, else `https://sqs.<region>.amazonaws.com/`. The
  /// client also trusts the certificates of `AWS_CA_BUNDLE` (see [AwsEndpoint]). If a variable is missing or the
  /// bundle cannot be read, the result is a `Fail` with each issue.
  static Checked<SqsClient> fromEnvironment({Map<String, String>? environment}) {
    final values = environment ?? Platform.environment;
    final credentials = AwsCredentials.fromEnvironment(environment: values);
    final region = AwsCredentials.regionFromEnvironment(environment: values);
    final http = AwsEndpoint.httpClient(values);
    switch ((credentials, region, http)) {
      case (Pass(value: final keys), Pass(value: final name), Pass(value: final client)):
        return Pass(
          SqsClient(
            signer: SigV4(keys, region: name, service: 'sqs'),
            endpoint: AwsEndpoint.of(values, 'SQS') ?? Uri.parse('https://sqs.$name.amazonaws.com/'),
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

  /// The address of the API, for example `https://sqs.eu-west-1.amazonaws.com/`.
  final Uri endpoint;

  final DateTime Function() _clock;
  final HttpClient _http;

  /// Calls the [operation], for example `SendMessage`, with the [input], and gives the output.
  Future<Checked<Map<String, Object?>>> call(String operation, Map<String, Object?> input) async {
    final body = utf8.encode(jsonEncode(input));
    final headers = {'content-type': 'application/x-amz-json-1.0', 'x-amz-target': 'AmazonSQS.$operation'};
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
      final type = '${data['__type'] ?? ''}'.split('#').last;
      return Fail(
        Issues.single(
          UpstreamFailed(
            'sqs',
            cause: '$type: ${data['message'] ?? data['Message'] ?? ''}',
            upstreamStatus: response.statusCode,
          ),
        ),
      );
    } on Object catch (error) {
      return Fail(Issues.single(UpstreamFailed('sqs', cause: error)));
    }
  }

  /// Gives the URL of the queue with the [name].
  Future<Checked<String>> queueUrl(String name) async => switch (await call('GetQueueUrl', {'QueueName': name})) {
    Pass(value: {'QueueUrl': final String url}) => Pass(url),
    Pass() => Fail(Issues.single(const UpstreamFailed('sqs', cause: 'GetQueueUrl gave no QueueUrl'))),
    Fail(:final issues) => Fail(issues),
  };

  /// Sends a message with the [body] to the queue at [queueUrl], and gives the id of the message.
  Future<Checked<String>> send(String queueUrl, String body) async =>
      switch (await call('SendMessage', {'QueueUrl': queueUrl, 'MessageBody': body})) {
        Pass(value: {'MessageId': final String id}) => Pass(id),
        Pass() => Fail(Issues.single(const UpstreamFailed('sqs', cause: 'SendMessage gave no MessageId'))),
        Fail(:final issues) => Fail(issues),
      };

  /// Receives at most [limit] messages (1 to 10) of the queue at [queueUrl].
  ///
  /// Each message stays hidden from other receives for [visibility]. If you do not delete or release a message in
  /// that time, the queue gives it again.
  ///
  /// If [wait] is zero, the default, the receive does not wait, and SQS reads only some of its servers. Then an empty
  /// result does not tell that the queue is empty. Give a [wait] of 1 to 20 seconds to read all servers.
  Future<Checked<List<SqsMessage>>> receive(
    String queueUrl, {
    int limit = 10,
    Duration? visibility,
    Duration wait = .zero,
  }) async {
    final received = await call('ReceiveMessage', {
      'QueueUrl': queueUrl,
      'MaxNumberOfMessages': limit,
      'WaitTimeSeconds': wait.inSeconds.clamp(0, 20),
      'MessageSystemAttributeNames': ['ApproximateReceiveCount'],
      'VisibilityTimeout': ?visibility?.inSeconds,
    });
    return switch (received) {
      Pass(:final value) => Pass([
        for (final message in (value['Messages'] as List<Object?>?) ?? const [])
          if (message case {
            'MessageId': final String id,
            'ReceiptHandle': final String handle,
            'Body': final String body,
          })
            SqsMessage(
              messageId: id,
              receiptHandle: handle,
              body: body,
              receiveCount: switch (message['Attributes']) {
                {'ApproximateReceiveCount': final String count} => int.tryParse(count),
                _ => null,
              },
            ),
      ]),
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Deletes the message of the [receiptHandle] from the queue at [queueUrl].
  Future<Checked<void>> delete(String queueUrl, String receiptHandle) async =>
      switch (await call('DeleteMessage', {'QueueUrl': queueUrl, 'ReceiptHandle': receiptHandle})) {
        Pass() => Checked.ok,
        Fail(:final issues) => Fail(issues),
      };

  /// Makes the message of the [receiptHandle] visible again at once, so that the next receive can get it.
  Future<Checked<void>> release(String queueUrl, String receiptHandle) async =>
      switch (await call('ChangeMessageVisibility', {
        'QueueUrl': queueUrl,
        'ReceiptHandle': receiptHandle,
        'VisibilityTimeout': 0,
      })) {
        Pass() => Checked.ok,
        Fail(:final issues) => Fail(issues),
      };

  /// Closes the connections of the client. Do not call a method after this method.
  void close() => _http.close(force: true);
}
