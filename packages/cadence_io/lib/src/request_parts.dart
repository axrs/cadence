/// The parts of a request that each server makes in the same way: the request id and the headers.
library;

import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart' show RequestId;

final _random = Random.secure();

/// Makes a new request id: `req_` and 24 hexadecimal digits, from 12 random bytes.
///
/// Each server of cadence makes its request ids with this function. Thus the logs show one form of request id.
RequestId newRequestId() =>
    RequestId('req_${[for (var i = 0; i < 12; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}');

/// Gives each value of each header of the `dart:io` [request], with the lowercase name.
///
/// A repeated header keeps all its values, in their sequence. The result has no `Transfer-Encoding`, because
/// `dart:io` already decoded the body.
Map<String, List<String>> headersOfHttpRequest(HttpRequest request) {
  final headers = <String, List<String>>{};
  request.headers.forEach((name, values) => headers[name.toLowerCase()] = values);
  headers.remove(HttpHeaders.transferEncodingHeader);
  return headers;
}
