/// The conformance adapters of AWS Lambda: API Gateway v1 and v2, Function URLs and load balancers.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:matcher/expect.dart';

import 'mk_events.dart';
import 'mk_runtime_api.dart';

/// Sends each request as a Lambda event through the invocation loop, and changes the response of the event back.
///
/// For each request, the adapter does these steps:
///
/// 1. It makes the event of the integration with `MkEvents.eventOf`, and encodes it as JSON.
/// 2. It puts the event in a [MkRuntimeApi], and runs `LambdaRuntime.serve` with `EventFormats.auto()`.
/// 3. It reads the response of the event, and changes it into a `RawResponse`.
///
/// The integrations are HTTPS, so the response has `Strict-Transport-Security`. The adapter puts it in
/// [transportHeaders].
///
/// The response headers in [listHeaders] can come as one line with commas. The adapter splits them again. For a list
/// header, HTTP makes the two forms equal (RFC 9110, section 5.3).
base class LambdaEventAdapter implements AdapterUnderTest {
  /// Makes the adapter for the integration [kind].
  LambdaEventAdapter(this.kind, {this.listHeaders = conformanceListHeaders});

  /// The integration that sends the events.
  final MkEventKind kind;

  /// The response headers that the adapter splits at commas.
  final Set<String> listHeaders;

  App<Object?, Object?>? _app;
  var _count = 0;

  @override
  Set<String> get transportHeaders => const {'strict-transport-security'};

  @override
  Future<void> start(App<Object?, Object?> app) async => _app = app;

  @override
  Future<RawResponse> send(RawRequest request) async {
    final app = _app!;
    final event = jsonDecode(jsonEncode(await MkEvents.eventOf(kind, request))) as Map<String, Object?>;
    final api = MkRuntimeApi()..enqueue(event, requestId: 'lambda_${++_count}');
    await LambdaRuntime(api).serve(init: () => Pass(app));
    return switch (api.takeResponse()) {
      Pass(:final value) => responseOf(value, listHeaders: listHeaders),
      // A list of codes gives the text of each code.
      // ignore: avoid-default-tostring
      Fail(:final issues) => fail('$kind gave no response: ${issues.map((issue) => issue.code).toList()}'),
    };
  }

  @override
  Future<void> stop() async => _app = null;
}

/// The conformance adapter of API Gateway REST APIs (payload 1.0).
final class LambdaV1Adapter extends LambdaEventAdapter {
  /// Makes the adapter.
  LambdaV1Adapter() : super(.apiGatewayV1);
}

/// The conformance adapter of API Gateway HTTP APIs (payload 2.0).
final class LambdaV2Adapter extends LambdaEventAdapter {
  /// Makes the adapter.
  LambdaV2Adapter() : super(.apiGatewayV2);
}

/// The conformance adapter of Lambda Function URLs.
final class FunctionUrlAdapter extends LambdaEventAdapter {
  /// Makes the adapter.
  FunctionUrlAdapter() : super(.functionUrl);
}

/// The conformance adapter of an Application Load Balancer. The default target group has multi-value headers.
///
/// Without multi-value headers, the load balancer keeps only the last value of a repeated query parameter or
/// request header. Also, the response can set only one cookie. Thus that form does not pass the conformance suite.
final class AlbAdapter extends LambdaEventAdapter {
  /// Makes the adapter. If [multiValueHeaders] is `false`, the target group has no multi-value headers.
  AlbAdapter({bool multiValueHeaders = true}) : super(multiValueHeaders ? .alb : .albSingleValue);
}

/// The response headers that the conformance app sends more than one time, apart from `Set-Cookie`.
const conformanceListHeaders = {'vary', 'x-echo-x-repeat'};

/// Changes the response of a Lambda event into a `RawResponse`.
///
/// The response can give the headers in `multiValueHeaders`, in `headers` and in `cookies`. If `isBase64Encoded`
/// is `true`, the body is base64. The headers in [listHeaders] are split at commas.
RawResponse responseOf(Map<String, Object?> payload, {Set<String> listHeaders = const {}}) {
  final pairs = [for (final (name, value) in _headerPairs(payload)) (name.toLowerCase(), value)];
  final text = payload['body'] as String? ?? '';
  final bytes = payload['isBase64Encoded'] == true ? base64Decode(text) : utf8.encode(text);
  return RawResponse(
    status: payload['statusCode']! as int,
    headers: _headersOf(listHeaders, pairs, _cookiesOf(payload)),
    body: EncodedBody.bytes(
      bytes,
      contentType: _lastValue('content-type', pairs),
      contentEncoding: _lastValue('content-encoding', pairs),
    ),
  );
}

/// Gives each header of the [payload]: first the headers in `multiValueHeaders`, then the headers in `headers`.
List<(String, String)> _headerPairs(Map<String, Object?> payload) => [
  if (payload['multiValueHeaders'] case final Map<String, Object?> many)
    for (final MapEntry(:key, :value) in many.entries)
      for (final item in value! as List<Object?>) (key, '${item ?? ''}'),
  if (payload['headers'] case final Map<String, Object?> single)
    for (final MapEntry(:key, :value) in single.entries) (key, '${value ?? ''}'),
];

/// Gives each cookie of the [payload], in `cookies`.
List<String> _cookiesOf(Map<String, Object?> payload) => [
  if (payload['cookies'] case final List<Object?> cookies)
    for (final cookie in cookies) '${cookie ?? ''}',
];

/// Gives the last value of the header [name] of the [pairs], or `null`.
String? _lastValue(String name, List<(String, String)> pairs) => [
  for (final (header, value) in pairs)
    if (header == name) value,
].lastOrNull;

/// Gives the headers of the [pairs] and the [cookies], apart from `Content-Type` and `Content-Encoding`.
///
/// The headers in [listHeaders] are split at commas.
Headers _headersOf(Set<String> listHeaders, List<(String, String)> pairs, List<String> cookies) => [
  for (final (name, value) in pairs)
    if (name != 'content-type' && name != 'content-encoding')
      for (final part in listHeaders.contains(name) ? value.split(',').map((part) => part.trim()) : [value])
        (name, part),
  for (final cookie in cookies) ('set-cookie', cookie),
].fold(const Headers.empty(), (headers, header) => headers.add(header.$1, header.$2));
