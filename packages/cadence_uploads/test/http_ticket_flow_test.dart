import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

/// The client of the app in this test: a `dart:io` `HttpClient`. cadence has no upload client.
final class Client {
  Client(this.base);

  final Uri base;
  final _http = HttpClient();

  /// Sends a request, and gives the status and the JSON body, or `null` if the body is empty.
  Future<(int, Object?)> send(
    String method,
    Uri url, {
    Object? json,
    List<int>? bytes,
    Map<String, String>? headers,
  }) async {
    final request = await _http.openUrl(method, url);
    headers?.forEach(request.headers.set);
    if (json != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(json)));
    } else if (bytes != null) {
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
  }

  Future<(int, Object?)> post(String path, [Object? json]) => send('POST', base.resolve(path), json: json);

  Future<(int, Object?)> get(String path) => send('GET', base.resolve(path));

  void close() => _http.close(force: true);
}

/// A free port of the local computer. The store must know the address of the app before the app starts.
Future<int> freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  test('a dart:io client runs the ticket flow over real HTTP with the local disk store', () async {
    final temporary = await Directory.systemTemp.createTemp('cadence_uploads_http_');
    addTearDown(() => temporary.delete(recursive: true));
    final port = await freePort();
    final base = Uri.parse('http://127.0.0.1:$port');
    final store = (await LocalDiskUploadStore.create(
      directory: '${temporary.path}/uploads',
      secret: List.generate(32, (i) => 255 - i),
      baseUrl: base,
    )).valueOrNull!;
    final uploads = Uploads<LocalDiskUploadStore>(
      store: (deps) => deps,
      purposes: const UploadPurposes({
        'avatar': UploadPurpose(types: {'image/*'}, maxBytes: 1024),
      }),
    );
    final app = MkApp<LocalDiskUploadStore>(
      routes: [...uploads.routes, store.route<LocalDiskUploadStore>()],
      dependencies: store,
      authenticator: MkAuthenticator.as('ann'),
      interceptors: [store.interceptor<LocalDiskUploadStore>()],
      security: const SecurityPolicy.strict(environment: Environment.local),
    );
    final server = (await startShelf(
      () async => Pass(app.app),
      host: InternetAddress.loopbackIPv4,
      port: port,
      out: StringBuffer(),
    )).valueOrNull!;
    addTearDown(server.close);
    final client = Client(base);
    addTearDown(client.close);

    final bytes = List.generate(300, (i) => i % 256);
    final digest = '${sha256.convert(bytes)}';

    // 1. Request a ticket.
    final (ticketStatus, ticket as Map<String, Object?>) = await client.post('/uploads', {
      'purpose': 'avatar',
      'contentType': 'image/png',
      'size': bytes.length,
      'sha256': digest,
    });
    expect(ticketStatus, 201, reason: '$ticket');
    final id = ticket['uploadId']! as String;

    // 2. Send the bytes to the URL of the ticket, with its headers.
    final url = Uri.parse(ticket['url']! as String);
    final headers = (ticket['headers']! as Map<String, Object?>).cast<String, String>();
    final (putStatus, _) = await client.send('PUT', url, bytes: bytes, headers: headers);
    expect(putStatus, 200);

    // 3. Complete the upload, and read its state.
    final (completeStatus, completed as Map<String, Object?>) = await client.post('/uploads/$id/complete');
    expect(completeStatus, 200, reason: '$completed');
    expect(completed['state'], 'ready');
    final (_, read as Map<String, Object?>) = await client.get('/uploads/$id');
    expect(read['state'], 'ready');

    // 4. The app claims the upload, and the bytes are on the disk.
    expect(await uploads.claim(store, id, purpose: 'avatar', subject: 'ann'), isPass());
    expect(File('${store.directory.path}/objects/$id').readAsBytesSync(), bytes);
  });
}
