/// A call of an AWS API with the AWS JSON 1.1 protocol and SigV4.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'sig_v4.dart';

/// Calls the [operation] of an AWS API with the JSON 1.1 protocol, and gives the output.
///
/// The [target] is the prefix of the header `x-amz-target`, for example `secretsmanager`. An error of the API gives a
/// `Fail` with `UpstreamFailed` for the [service], with the type and the message of the error. This function does not
/// throw.
Future<Checked<Map<String, Object?>>> awsJsonCall({
  required String service,
  required String target,
  required String operation,
  required Map<String, Object?> input,
  required SigV4 signer,
  required Uri endpoint,
  required DateTime Function() clock,
  required HttpClient http,
}) async {
  final body = utf8.encode(jsonEncode(input));
  final headers = {'content-type': 'application/x-amz-json-1.1', 'x-amz-target': '$target.$operation'};
  final signed = signer.signHeaders(method: 'POST', url: endpoint, at: clock(), headers: headers, body: body);
  try {
    final request = await http.postUrl(endpoint);
    for (final MapEntry(:key, :value) in {...headers, ...signed}.entries) {
      request.headers.set(key, value, preserveHeaderCase: true);
    }
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    final data = text.isEmpty ? const <String, Object?>{} : jsonDecode(text) as Map<String, Object?>;
    if (response.statusCode == 200) return Pass(data);
    final type = '${data['__type'] ?? ''}'.split('#').lastOrNull ?? '';
    return Fail(
      Issues.single(
        UpstreamFailed(
          service,
          cause: '$type: ${data['message'] ?? data['Message'] ?? ''}',
          upstreamStatus: response.statusCode,
        ),
      ),
    );
  } on Object catch (error) {
    return Fail(Issues.single(UpstreamFailed(service, cause: error)));
  }
}
