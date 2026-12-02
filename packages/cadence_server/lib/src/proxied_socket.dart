/// The connections that the supervisor copies to a worker, with the address of the client.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/cadence.dart' show constantTimeEquals;

/// The environment variable that gives each worker the secret of the first line of a connection.
const workerSecretVariable = 'CADENCE_WORKER_SECRET';

/// The longest first line that a worker reads, in bytes.
const _maxLine = 512;

/// Gives the first line that the supervisor writes on a connection to a worker: the [secret], and the [address] and
/// the [port] of the client.
///
/// The line is `CADENCE 1 <secret> <address> <port>`, and a CRLF.
List<int> connectionLine(String secret, InternetAddress address, int port) =>
    ascii.encode('CADENCE 1 $secret ${address.address} $port\r\n');

/// A server socket of a worker that reads the first line of each connection, and then gives the connection to the
/// `dart:io` server.
///
/// The first line has the address of the client, which the supervisor got. Thus `HttpRequest.connectionInfo` has
/// the address and the port of the real client, not of the supervisor, and `ClientIp` sees the real client.
///
/// If the first line is not correct, or does not have the [secret], the socket closes the connection. Thus a
/// process that connects straight to the loopback port of the worker cannot give a false address.
final class ProxiedServerSocket extends Stream<Socket> implements ServerSocket {
  /// Makes the server socket that reads the connections of [_inner].
  ProxiedServerSocket(this._inner, this.secret);

  final ServerSocket _inner;

  /// The secret that the first line of each connection must have.
  final String secret;

  @override
  InternetAddress get address => _inner.address;

  @override
  int get port => _inner.port;

  @override
  Future<ServerSocket> close() async {
    await _inner.close();
    return this;
  }

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket event)? onData, {
    // The method of `Stream` has this type.
    // ignore: prefer-explicit-function-type
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    // Read the first line of each connection on its own. A slow client does not stop the other connections.
    final ready = StreamController<Socket>();
    final accepted = _inner.listen(
      (socket) => unawaited(
        _read(socket).then((proxied) {
          if (proxied != null && !ready.isClosed) ready.add(proxied);
        }),
      ),
      onError: ready.addError,
      // The stream does not wait for the close.
      // ignore: avoid-passing-async-when-sync-expected
      onDone: ready.close,
    );
    ready
      ..onPause = accepted.pause
      ..onResume = accepted.resume
      ..onCancel = accepted.cancel;
    return ready.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  /// Reads the first line of [socket], and gives the socket with the address of the client, or `null`.
  ///
  /// If the line does not come in 10 seconds, closes the connection.
  Future<Socket?> _read(Socket socket) {
    final ready = Completer<Socket?>();
    final reading = (
      socket: socket,
      ready: ready,
      rest: StreamController<Uint8List>(sync: true),
      buffer: <int>[],
      timer: Timer(const Duration(seconds: 10), () => _refuse(socket, ready)),
    );
    final subscription = socket.listen(
      (chunk) => _onChunk(reading, chunk),
      onError: (Object error, StackTrace stackTrace) => _onReadError(reading, error, stackTrace),
      onDone: () => _onReadDone(reading),
    );
    reading.rest
      ..onPause = subscription.pause
      ..onResume = subscription.resume
      ..onCancel = subscription.cancel;
    return ready.future;
  }

  /// Adds the [chunk] to the first line of the [reading]. After the first line, gives the chunk to the rest.
  ///
  /// If the line is complete and correct, completes the socket with the address of the client.
  void _onChunk(_Reading reading, Uint8List chunk) {
    final (:socket, :ready, :rest, :buffer, :timer) = reading;
    if (ready.isCompleted) return rest.add(chunk);
    buffer.addAll(chunk);
    final end = _crlfIn(buffer);
    if (end < 0) {
      if (buffer.length > _maxLine) _refuse(socket, ready);
      return;
    }
    timer.cancel();
    final client = end > _maxLine ? null : _clientOf(buffer.sublist(0, end));
    if (client == null) return _refuse(socket, ready);
    ready.complete(_ProxiedSocket(socket, rest.stream, remoteAddress: client.$1, remotePort: client.$2));
    if (end + 2 < buffer.length) rest.add(Uint8List.fromList(buffer.sublist(end + 2)));
  }

  /// Gives the [error] to the rest of the [reading]. Before the first line, refuses the connection.
  void _onReadError(_Reading reading, Object error, StackTrace stackTrace) {
    if (reading.ready.isCompleted) return reading.rest.addError(error, stackTrace);
    reading.timer.cancel();
    _refuse(reading.socket, reading.ready);
  }

  /// Stops the [reading] when the socket closes. Before the first line, the result is `null`.
  void _onReadDone(_Reading reading) {
    reading.timer.cancel();
    if (!reading.ready.isCompleted) reading.ready.complete(null);
    unawaited(reading.rest.close());
  }

  /// Gives the index of the first CRLF in [bytes], or -1.
  static int _crlfIn(List<int> bytes) {
    for (var i = 0; i + 1 < bytes.length; i++) {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (bytes[i] == 0x0d && bytes[i + 1] == 0x0a) return i;
    }
    return -1;
  }

  /// Gives the address and the port of the client in the first [line], or `null` if the line is not correct.
  (InternetAddress, int)? _clientOf(List<int> line) {
    final parts = ascii.decode(line, allowInvalid: true).split(' ');
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    if (parts.length != 5 || parts[0] != 'CADENCE' || parts[1] != '1' || !_same(parts[2], secret)) return null;
    // ignore: avoid-unsafe-collection-methods
    final address = InternetAddress.tryParse(parts[3]);
    // ignore: avoid-unsafe-collection-methods
    final port = int.tryParse(parts[4]);
    if (address == null || port == null || port < 0 || port > 65535) return null;
    return (address, port);
  }

  /// Compares the UTF-8 bytes of [a] and [b] in a time that does not depend on the first different byte.
  static bool _same(String a, String b) => constantTimeEquals(utf8.encode(a), utf8.encode(b));

  void _refuse(Socket socket, Completer<Socket?> ready) {
    if (!ready.isCompleted) ready.complete(null);
    socket.destroy();
  }
}

/// The state of the read of the first line of one connection.
///
/// The `buffer` has the bytes before the end of the first line. The `rest` gets the bytes after that line.
typedef _Reading = ({
  Socket socket,
  Completer<Socket?> ready,
  StreamController<Uint8List> rest,
  List<int> buffer,
  Timer timer,
});

/// A socket with the address of the client from the first line, and the bytes after that line.
final class _ProxiedSocket extends Stream<Uint8List> implements Socket {
  _ProxiedSocket(this._inner, this._rest, {required this.remoteAddress, required this.remotePort});

  final Socket _inner;
  final Stream<Uint8List> _rest;

  @override
  final InternetAddress remoteAddress;

  @override
  final int remotePort;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    // The method of `Stream` has this type.
    // ignore: prefer-explicit-function-type
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _rest.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  InternetAddress get address => _inner.address;

  @override
  int get port => _inner.port;

  @override
  Encoding get encoding => _inner.encoding;

  @override
  set encoding(Encoding value) => _inner.encoding = value;

  @override
  Future<void> get done => _inner.done;

  @override
  void add(List<int> data) => _inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) => _inner.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) => _inner.addStream(stream);

  @override
  Future<void> close() => _inner.close();

  @override
  void destroy() => _inner.destroy();

  @override
  Future<void> flush() => _inner.flush();

  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);

  @override
  bool setOption(SocketOption option, bool enabled) => _inner.setOption(option, enabled);

  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);

  @override
  void write(Object? object) => _inner.write(object);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) => _inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _inner.writeln(object);
}
