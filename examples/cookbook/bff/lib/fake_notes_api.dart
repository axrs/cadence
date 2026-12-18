/// A fake of the notes API: a small HTTP server in the process, for the tests and for a run on a local machine.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A call that the fake got: the method, the path and the headers.
typedef NotesCall = ({String method, String path, Map<String, String> headers});

/// A fake of the notes API on a local port. It keeps the notes in memory.
///
/// - `POST /tokens` with `{"user", "password"}` gives the token `tok_<user>`. The password is `correct horse`.
///   Another password gives `401`.
/// - `GET /notes` with `Authorization: Bearer <token>` gives the notes of the token as a JSON list.
/// - `POST /notes` with `{"text"}` adds a note, and gives `201`.
final class FakeNotesApiServer {
  FakeNotesApiServer._(this._server) {
    _server.listen((request) => unawaited(_handle(request)));
  }

  /// Starts the fake on the [port]. The port `0` uses a free port.
  static Future<FakeNotesApiServer> start({int port = 0}) async =>
      FakeNotesApiServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, port));

  final HttpServer _server;

  /// The URL of the fake.
  Uri get url => Uri.parse('http://localhost:${_server.port}');

  /// The calls that the fake got, in sequence.
  final calls = <NotesCall>[];

  /// The notes of each token.
  final stored = <String, List<String>>{};

  /// If it has a value, `GET /notes` and `POST /notes` give this status with `Retry-After: 5`, for example `503`.
  int? failWith;

  /// If it has a value, `GET /notes` gives this body in place of the notes.
  String? listBody;

  /// Stops the fake.
  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(', '));
    calls.add((method: request.method, path: request.uri.path, headers: headers));
    final text = await utf8.decodeStream(request);
    final response = request.response;
    final token = headers['authorization']?.replaceFirst('Bearer ', '');
    switch ((request.method, request.uri.path)) {
      case ('POST', '/tokens'):
        final body = jsonDecode(text) as Map<String, Object?>;
        if (body['password'] == 'correct horse') {
          response.write('tok_${body['user'] ?? ''}');
        } else {
          response.statusCode = 401;
        }
      case ('GET' || 'POST', '/notes') when failWith != null:
        response
          ..statusCode = failWith!
          ..headers.set('retry-after', '5');
      case ('GET' || 'POST', '/notes') when token == null || !token.startsWith('tok_'):
        response.statusCode = 401;
      case ('GET', '/notes'):
        response
          ..headers.contentType = .json
          ..write(listBody ?? jsonEncode(stored[token] ?? const <String>[]));
      case ('POST', '/notes'):
        (stored[token!] ??= []).add((jsonDecode(text) as Map<String, Object?>)['text']! as String);
        response.statusCode = 201;
      default:
        response.statusCode = 404;
    }
    await response.close();
  }
}
