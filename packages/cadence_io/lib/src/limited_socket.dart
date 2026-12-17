/// The raw connection of a WebSocket, with a limit on the size of each message.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The raw bytes of an upgraded connection. It has:
///
/// - the `input` from the client, and the `output` to the client;
/// - the `key` of the header `Sec-WebSocket-Key`;
/// - the `address` and the `port` of the client.
typedef RawConnection = ({
  Stream<Uint8List> input,
  StreamSink<List<int>> output,
  String key,
  InternetAddress address,
  int port,
});

/// The text that RFC 6455 adds to the key of the client to make the accept value.
const _acceptGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

/// Gives the `101` response that accepts the open of a WebSocket with the [key] of the client.
///
/// The response has no extension. Thus the client does not compress its messages.
List<int> handshakeOf(String key) {
  final accept = base64.encode(sha1.convert(latin1.encode('$key$_acceptGuid')).bytes);
  return latin1.encode(
    'HTTP/1.1 101 Switching Protocols\r\n'
    'Upgrade: websocket\r\n'
    'Connection: Upgrade\r\n'
    'Sec-WebSocket-Accept: $accept\r\n\r\n',
  );
}

/// A [Socket] for `WebSocket.fromUpgradedSocket` that gives the bytes of the client only while each message is in
/// the `limit`.
///
/// The socket reads the head of each frame before it gives the bytes of the frame. If a data message gets more than
/// `limit` bytes, the socket calls `onTooLarge`, and discards each later byte. The socket does not keep the bytes of
/// the message. A message in many frames counts as one message.
///
/// The socket still reads the bytes that it discards. Thus the client gets the close of the WebSocket. If a socket
/// closes with bytes that it did not read, TCP can reset the connection, and the client does not get the close.
///
/// The WebSocket of `dart:io` uses only the input, `addStream`, `close` and the address. The other members throw an
/// `UnsupportedError`.
final class LimitedSocket extends Stream<Uint8List> implements Socket {
  /// Makes the socket of the [raw] connection.
  LimitedSocket(RawConnection raw, {required int limit, required void Function() onTooLarge})
    : _input = raw.input.transform(_limitOf(limit, onTooLarge)),
      _output = raw.output,
      remoteAddress = raw.address,
      remotePort = raw.port;

  final Stream<Uint8List> _input;

  final StreamSink<List<int>> _output;

  @override
  final InternetAddress remoteAddress;

  @override
  final int remotePort;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _input.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  void add(List<int> data) => _output.add(data);

  @override
  Future<void> addStream(Stream<List<int>> stream) => _output.addStream(stream);

  @override
  Future<void> close() async => _output.close();

  @override
  Future<void> get done => _output.done;

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('A LimitedSocket does not support ${invocation.memberName}.');
}

/// The state of the frames of a client. It has:
///
/// - the bytes of the head of the frame now;
/// - the bytes of the payload of that frame that are not read yet;
/// - the bytes of the data message now.
typedef _Frames = ({List<int> head, int payload, int message});

/// Gives the transformer that discards each chunk from the start of a message larger than [limit]. At that start, it
/// calls [onTooLarge] one time.
StreamTransformer<Uint8List, Uint8List> _limitOf(int limit, void Function() onTooLarge) =>
    StreamTransformer.fromBind((input) async* {
      _Frames frames = (head: const [], payload: 0, message: 0);
      await for (final chunk in input) {
        if (frames.message > limit) continue;
        frames = _read(frames, chunk, limit);
        if (frames.message > limit) {
          onTooLarge();
        } else {
          yield chunk;
        }
      }
    });

/// Gives the state of the [frames] after the bytes of [chunk]. If a message gets more than [limit] bytes, the method
/// stops, and the `message` of the state is larger than [limit].
_Frames _read(_Frames frames, Uint8List chunk, int limit) {
  var state = frames;
  var index = 0;
  while (index < chunk.length && state.message <= limit) {
    if (state.payload > 0) {
      final skipped = min(state.payload, chunk.length - index);
      state = (head: state.head, payload: state.payload - skipped, message: state.message);
      index += skipped;
    } else {
      state = _headByte(state, chunk[index++], limit);
    }
  }
  return state;
}

/// Adds the [byte] to the head of the [frames]. If the head is complete, counts its payload.
_Frames _headByte(_Frames frames, int byte, int limit) {
  final head = [...frames.head, byte];
  if (_headLength(head) != head.length) return (head: head, payload: frames.payload, message: frames.message);
  return _counted(head, frames.message, limit);
}

/// The length of the [head] of a frame, or `0` if the head does not have its first two bytes yet.
int _headLength(List<int> head) {
  if (head.length < 2) return 0;
  final length = head[1] & 0x7f;
  final extended = length == 126 ? 2 : (length == 127 ? 8 : 0);
  final mask = (head[1] & 0x80) != 0 ? 4 : 0;
  return 2 + extended + mask;
}

/// Gives the state after the complete [head]. A control frame does not count in the [message].
///
/// A negative length makes the message larger than [limit].
_Frames _counted(List<int> head, int message, int limit) {
  final length = _payloadLength(head);
  final payload = length < 0 ? 0 : length;
  final opcode = head[0] & 0x0f;
  if (opcode >= 8) return (head: const [], payload: payload, message: message);
  final total = length < 0 ? limit + 1 : (opcode == 0 ? message + length : length);
  return (head: const [], payload: payload, message: total);
}

/// The length of the payload in the [head]. A length of 8 bytes with the first bit set gives a negative number.
int _payloadLength(List<int> head) {
  final length = head[1] & 0x7f;
  if (length < 126) return length;
  final bytes = head.sublist(2, length == 126 ? 4 : 10);
  return bytes.fold(0, (value, byte) => (value << 8) | byte);
}
