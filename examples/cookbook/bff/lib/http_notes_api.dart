/// The client of the notes API with `package:http`.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'notes_api.dart';

// #docregion http
/// A [NotesApi] that sends each call with `package:http` to the notes API at [url].
///
/// An error of the network is an `Exception` of `package:http`. `ctx.outbound` gives `UpstreamFailed` for it.
final class HttpNotesApi implements NotesApi {
  /// Makes the client of the notes API at [url]. Give a [client] to share one, or for a test.
  HttpNotesApi(this.url, {http.Client? client}) : client = client ?? http.Client();

  /// The URL of the notes API, for example `http://localhost:8081`.
  final Uri url;

  /// The HTTP client. It keeps the connections between calls.
  final http.Client client;

  @override
  Future<NotesAnswer> token(String user, String password, Map<String, String> headers) async => _answer(
    await client.post(
      url.resolve('/tokens'),
      headers: {...headers, 'content-type': 'application/json'},
      body: jsonEncode({'user': user, 'password': password}),
    ),
  );

  @override
  Future<NotesAnswer> notes(Map<String, String> headers) async =>
      _answer(await client.get(url.resolve('/notes'), headers: headers));

  @override
  Future<NotesAnswer> addNote(String text, Map<String, String> headers) async => _answer(
    await client.post(
      url.resolve('/notes'),
      headers: {...headers, 'content-type': 'application/json'},
      body: jsonEncode({'text': text}),
    ),
  );

  /// Closes the connections of the [client].
  void close() => client.close();

  static NotesAnswer _answer(http.Response response) =>
      (status: response.statusCode, retryAfter: response.headers['retry-after'], body: response.body);
}
// #enddocregion http
