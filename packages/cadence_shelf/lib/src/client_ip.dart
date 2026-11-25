/// The connection view of a shelf request, for the `ClientIp` strategy of `cadence_io`.
library;

import 'dart:io';

import 'package:cadence_io/cadence_io.dart';
import 'package:shelf/shelf.dart' as shelf;

/// Makes the [ConnectionView] of the shelf [request]: the requested URI, each header value, and the address of the
/// socket that `shelf_io` gives.
///
/// The URI has no part from a forwarded header ([connectionUri]). `shelf_io` takes the scheme from
/// `X-Forwarded-Proto` and the host from `X-Forwarded-Host`, which a client can send. Give [secure] `true` if the
/// server ends TLS itself.
ConnectionView connectionViewOf(shelf.Request request, {bool secure = false}) {
  final headers = {for (final MapEntry(:key, :value) in request.headersAll.entries) key.toLowerCase(): value};
  return ConnectionView(
    requestedUri: connectionUri(request.requestedUri, headers, secure: secure),
    headers: headers,
    socketAddress: switch (request.context['shelf.io.connection_info']) {
      final HttpConnectionInfo info => info.remoteAddress.address,
      _ => null,
    },
  );
}
