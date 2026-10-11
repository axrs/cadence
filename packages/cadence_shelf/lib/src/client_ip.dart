/// The strategy of `cadence_io` that decides the IP address of the client, for a shelf request.
library;

import 'dart:io';

import 'package:cadence_io/cadence_io.dart';
import 'package:shelf/shelf.dart' as shelf;

/// Makes the [ConnectionView] of the shelf [request]: the requested URI, each header value, and the address of the
/// socket that `shelf_io` gives.
ConnectionView connectionViewOf(shelf.Request request) => ConnectionView(
  requestedUri: request.requestedUri,
  headers: {for (final MapEntry(:key, :value) in request.headersAll.entries) key.toLowerCase(): value},
  socketAddress: switch (request.context['shelf.io.connection_info']) {
    final HttpConnectionInfo info => info.remoteAddress.address,
    _ => null,
  },
);

/// The methods of [ClientIp] for a shelf request.
extension ShelfClientIp on ClientIp {
  /// Gives the IP address of the client of [request], or `null` if the strategy cannot find a valid address.
  ///
  /// This method does not throw.
  String? resolve(shelf.Request request) => addressOf(connectionViewOf(request));

  /// Whether the client sent [request] with HTTPS. This method does not throw.
  bool isHttps(shelf.Request request) => httpsOf(connectionViewOf(request));

  /// The URI of [request], with the scheme `https` if [isHttps] is `true`.
  Uri uriOf(shelf.Request request) => uriFrom(connectionViewOf(request));
}
