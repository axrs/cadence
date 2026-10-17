/// The response streaming of AWS Lambda.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'event_format.dart';
import 'payload_limits.dart';

/// How the integration calls the function. The function cannot see it in the event, so the app tells the runtime.
enum InvokeMode {
  /// The integration waits for the full response, as JSON of at most 6 MB. This is the default of Lambda.
  buffered,

  /// The integration reads the response as a stream of at most 200 MB.
  ///
  /// Use it for a Function URL with the invoke mode `RESPONSE_STREAM`, and for an API Gateway integration with the
  /// response transfer mode `STREAM`. A load balancer cannot stream.
  responseStream,
}

/// The content type of a streamed HTTP response: a JSON prelude, 8 null bytes, and the body.
const httpIntegrationResponseType = 'application/vnd.awslambda.http-integration-response';

/// The bytes between the prelude and the body. API Gateway must find them in the first 16 KB.
const _delimiter = [0, 0, 0, 0, 0, 0, 0, 0];

/// Changes the [response] into the stream of an HTTP integration with response streaming.
///
/// The stream starts with the prelude: the status, the headers and the cookies, as JSON. Then come 8 null bytes,
/// and then the body. A stream body is not read into memory: each chunk goes on when the body gives it.
Stream<List<int>> httpIntegrationStream(RawResponse response) async* {
  final headers = responseHeaders(response);
  final cookies = headers.remove('set-cookie') ?? const [];
  yield utf8.encode(
    jsonEncode({
      'statusCode': response.status,
      'headers': {for (final MapEntry(:key, :value) in headers.entries) key: value.join(',')},
      if (cookies.isNotEmpty) 'cookies': cookies,
    }),
  );
  yield _delimiter;
  final body = response.body;
  if (body.stream case final stream?) {
    yield* stream;
  } else if (body.bytes case final bytes? when bytes.isNotEmpty) {
    yield bytes;
  }
}

/// Gives a warning for each streaming route of [listing]. A buffered integration reads each of these streams into
/// memory, up to 6 MB.
///
/// Each warning is `Inconsistent` with the rule `stream_buffered`, at the route of the endpoint.
List<Issue> bufferedStreamWarnings(RouteListing listing) {
  final startup = StartupIssues();
  for (final route in listing.streaming) {
    startup.route(
      route.endpoint,
      const Inconsistent(['responses'], 'stream_buffered'),
      '${route.method.value} ${route.path} streams, but a buffered integration reads the full response into memory, '
      'up to 6 MB. Use InvokeMode.responseStream on a streaming integration, or an export job.',
      severity: Severity.warning,
    );
  }
  return startup.warnings;
}

/// Gives the listing of the routes of [app] on Lambda with the [invokeMode].
///
/// The listing has a warning for each body limit above the Lambda payload, from `bodyLimitWarnings`. With
/// `InvokeMode.buffered`, it also has a warning for each streaming route, from [bufferedStreamWarnings].
RouteListing describeOnLambda(App<Object?, Object?> app, {InvokeMode invokeMode = InvokeMode.buffered}) {
  final listing = app.describe();
  return listing.withWarnings([
    ...bodyLimitWarnings(app),
    if (invokeMode == InvokeMode.buffered) ...bufferedStreamWarnings(listing),
  ]);
}
