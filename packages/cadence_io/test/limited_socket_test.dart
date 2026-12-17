import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_io/src/limited_socket.dart';
import 'package:test/test.dart';

/// Gives the head of a masked frame of a client, with the [opcode], the [fin] bit and the [length] of the payload.
Uint8List _head(int opcode, int length, {bool fin = true}) {
  final first = (fin ? 0x80 : 0) | opcode;
  final size = switch (length) {
    < 126 => [0x80 | length],
    < 0x10000 => [0x80 | 126, length >> 8, length & 0xff],
    _ => [0x80 | 127, for (var shift = 56; shift >= 0; shift -= 8) (length >> shift) & 0xff],
  };
  return Uint8List.fromList([first, ...size, 1, 2, 3, 4]);
}

/// Gives a masked frame of a client with [length] bytes of payload.
Uint8List _frame(int opcode, int length, {bool fin = true}) =>
    Uint8List.fromList([..._head(opcode, length, fin: fin), ...List.filled(length, 0)]);

/// The chunks that the socket gives, and the count of the calls of `onTooLarge`, for the [chunks] of a client.
Future<(List<Uint8List>, int)> _read(List<Uint8List> chunks, {int limit = 25}) async {
  var tooLarge = 0;
  final socket = LimitedSocket(
    (
      input: Stream.fromIterable(chunks),
      output: StreamController<List<int>>().sink,
      key: 'key',
      address: InternetAddress.loopbackIPv4,
      port: 1,
    ),
    limit: limit,
    onTooLarge: () => tooLarge++,
  );
  return (await socket.toList(), tooLarge);
}

void main() {
  test('the handshake has the accept value of RFC 6455 and no extension', () {
    final text = latin1.decode(handshakeOf('dGhlIHNhbXBsZSBub25jZQ=='));
    expect(text, startsWith('HTTP/1.1 101 Switching Protocols\r\n'));
    expect(text, contains('Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n'));
    expect(text.toLowerCase(), isNot(contains('extensions')));
    expect(text, endsWith('\r\n\r\n'));
  });

  test('messages in the limit go through, in each size of chunk', () async {
    final bytes = [..._frame(1, 25), ..._frame(1, 20, fin: false), ..._frame(0, 5), ..._frame(9, 3)];
    final chunks = [for (var i = 0; i < bytes.length; i += 3) Uint8List.fromList(bytes.skip(i).take(3).toList())];
    final (read, tooLarge) = await _read(chunks);
    expect(read.expand((chunk) => chunk), bytes);
    expect(tooLarge, 0);
  });

  test('a message in many frames counts as one message, and a ping does not count', () async {
    final (read, tooLarge) = await _read([
      _frame(1, 10, fin: false),
      _frame(9, 100),
      _frame(0, 10, fin: false),
      _frame(0, 10),
    ]);
    expect(read, hasLength(3));
    expect(tooLarge, 1);
  });

  test('a long length stops the input before the payload, and the later chunks are discarded', () async {
    final (read, tooLarge) = await _read([_head(1, 1 << 40), _frame(1, 5), _frame(1, 5)]);
    expect(read, isEmpty);
    expect(tooLarge, 1);
  });

  test('a length of 8 bytes with the first bit set stops the input', () async {
    final head = _head(1, 0x10000)..[2] = 0x80;
    final (read, tooLarge) = await _read([head]);
    expect(read, isEmpty);
    expect(tooLarge, 1);
  });

  test('a medium length of 2 bytes counts in the limit', () async {
    expect((await _read([_frame(1, 300)], limit: 300)).$2, 0);
    expect((await _read([_frame(1, 301)], limit: 300)).$2, 1);
  });
}
