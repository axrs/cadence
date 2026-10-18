import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

import 'support/send.dart';

const json = {'content-type': 'application/json'};

/// Asks for the message of [path] until it is [expected], for at most one second. The engine delivers the effects
/// after the response.
Future<String> eventually(String path, String expected) async {
  var message = '';
  for (var i = 0; i < 100 && message != expected; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    message = (jsonOf(await send(HttpMethod.get, path))! as Map)['message']! as String;
  }
  return message;
}

void main() {
  test('the stream gives one NDJSON line for each colour', () async {
    final response = await send(HttpMethod.get, '/pipeline/stream', headers: {'accept': 'application/x-ndjson'});
    expect(
      response.status,
      200,
      reason: '${response.body.contentType} ${utf8.decode(response.body.bytes ?? const [])}',
    );
    expect(response.body.contentType, startsWith('application/x-ndjson'));
    final lines = await response.body.stream!.transform(utf8.decoder).transform(const LineSplitter()).toList();
    expect(lines, [
      for (final colour in ['amber', 'black', 'blue', 'cyan', 'green', 'red', 'white']) '"$colour"',
    ]);
  });

  test('an event goes through the outbox, and the engine delivers it after the response', () async {
    final response = await send(HttpMethod.post, '/pipeline/events', headers: json, body: '{"title":"tea"}');
    expect(response.status, 202);
    expect(await eventually('/pipeline/events', 'delivered: tea'), 'delivered: tea');
  });

  test('a job goes in the queue after the commit', () async {
    final response = await send(HttpMethod.post, '/pipeline/jobs', headers: json, body: '{"title":"tea"}');
    expect(response.status, 202);
    expect(await eventually('/pipeline/jobs', 'queued: 1'), 'queued: 1');
  });

  test('an upload ticket goes to the upload store, and the state of the upload is pending', () async {
    final ticket = await send(
      HttpMethod.post,
      '/uploads',
      headers: {...json, 'authorization': 'Bearer usr_1'},
      body: '{"purpose":"note-image","contentType":"image/png","size":1024}',
    );
    expect(ticket.status, 201, reason: utf8.decode(ticket.body.bytes!));
    final body = jsonOf(ticket)! as Map<String, Object?>;
    expect(body['url'], startsWith('https://uploads.mk.test'));
    final state = await send(
      HttpMethod.get,
      '/uploads/${body['uploadId']}',
      headers: {'authorization': 'Bearer usr_1'},
    );
    expect(state.status, 200, reason: utf8.decode(state.body.bytes!));
    expect(jsonOf(state), containsPair('state', 'pending'));
  });
}
