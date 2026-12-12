/// A treble wire that sends each request to an `MkApp` in the same process.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test_api/scaffolding.dart' show registerException;
import 'package:treble/treble.dart' as treble;

/// Sends each treble request through the engine of an `MkApp`, with no HTTP.
///
/// The client code runs against the real handlers. The `MkApp` does the after-response work and the checks of
/// strict mode for each request, as for `MkApp.send`.
///
/// treble changes an error of a wire into an `Err`, so a failure of the `MkApp` cannot stop the test there. Thus
/// the wire reports the failure to the current test, and gives an `Err` with an `UnexpectedFailure`. The test fails
/// also if the client code continues after the `Err`.
final class MkAppWire implements treble.Wire {
  /// Makes the wire for the [app].
  const MkAppWire(this.app);

  /// The app that answers.
  final MkApp<Object?> app;

  @override
  Future<treble.Result<treble.Response>> send(treble.Request request) async {
    if (request.cancelToken?.isCancelled ?? false) return const treble.Err(treble.CancelledFailure());
    switch (request.body.encode()) {
      case treble.Err(:final failure):
        return treble.Err(failure);
      case treble.Ok(value: final encoded):
        return _sent(await _mkOf(request, encoded));
    }
  }

  /// Gives the request of the [MkApp] for the treble [request] with its [encoded] body.
  static Future<MkRequest> _mkOf(treble.Request request, treble.EncodedBody encoded) async {
    final bytes = encoded.bytes ?? [for (final chunk in await encoded.stream!.toList()) ...chunk];
    final uri = request.uri;
    final mk = _headersOf(request, encoded).entries.fold(
      MkRequest(request.method.toCadence(), uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path),
      (mk, entry) => mk.header(entry.key, entry.value),
    );
    return bytes.isEmpty ? mk : mk.raw(bytes);
  }

  /// Gives the headers of the [request], with the content type and the content encoding of the [encoded] body.
  static cadence.Headers _headersOf(treble.Request request, treble.EncodedBody encoded) {
    var headers = request.headers.toCadence();
    final header = headers.contains('content-type') ? headers.values('content-type').join(', ') : null;
    final type = encoded.contentTypeFor(header);
    if (type != null && type != header) headers = headers.set('content-type', type);
    if (encoded.contentEncoding case final encoding? when !headers.contains('content-encoding')) {
      headers = headers.set('content-encoding', encoding);
    }
    return headers;
  }

  /// Sends the [mk] request to the app, and gives the treble response.
  ///
  /// If the app throws, registers the error with the test, and gives an `Err`.
  Future<treble.Result<treble.Response>> _sent(MkRequest mk) async {
    try {
      final response = await app.send(mk);
      return treble.Ok(_response(response.response, response.bytes));
    } on Object catch (error, stackTrace) {
      registerException(error, stackTrace);
      return treble.Err(treble.UnexpectedFailure('The MkApp failed the test: $error', cause: error));
    }
  }

  static treble.Response _response(cadence.RawResponse raw, Uint8List bytes) {
    var headers = raw.headers.toTreble();
    final body = raw.body;
    if (body.contentType case final type? when !headers.contains('content-type')) {
      headers = headers.set('content-type', type);
    }
    if (body.contentEncoding case final encoding? when !headers.contains('content-encoding')) {
      headers = headers.set('content-encoding', encoding);
    }
    return treble.DefaultResponse(status: raw.status, headers: headers, bytes: bytes);
  }
}

/// Gives the treble wire of an `MkApp`.
extension MkAppTreble on MkApp<Object?> {
  /// A wire that sends each request to this app, in the same process. See [MkAppWire].
  treble.Wire get wire => MkAppWire(this);
}
