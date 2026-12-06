import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class Note {
  const Note(this.text);
  final String text;

  static const contract = Contract<Note>(name: 'Note', schema: ObjectRule(_read), toData: _toData);

  static Checked<Note> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
    return f.build(() => Note(text.value));
  }

  static Object? _toData(Note n) => {'text': n.text};
}

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Answers with a note and its own `X-Request-Id`. The id `throws` makes the handler throw.
final class NoteHandler extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming == 'throws') throw StateError('broken');
    return Reply.ok(Note.contract.of(Note(incoming)), headers: Headers.of({'X-Request-Id': 'from-handler'}));
  }
}

final app = App.build<Object?, Object?>(
  routes: [
    Route.of(
      const Endpoint<String>(
        name: 'GetNote',
        method: HttpMethod.get,
        path: '/notes/:id',
        incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
        authentication: .none,
        responses: {},
      ),
      (deps) => NoteHandler(),
    ),
  ],
  root: null,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

RawRequest request(HttpMethod method, String path) => RawRequest(
  method: method,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_7'), source: 'test'),
);

void main() {
  group('X-Request-Id', () {
    for (final (name, sent) in [
      ('a 200', request(HttpMethod.get, '/notes/n1')),
      ('a 404 problem', request(HttpMethod.get, '/orders/1')),
      ('a 405 problem', request(HttpMethod.delete, '/notes/n1')),
      ('a 204 for OPTIONS', request(HttpMethod.options, '/notes/n1')),
      ('a 500 of the safety net', request(HttpMethod.get, '/notes/throws')),
    ]) {
      test('$name has the id of the request', () async {
        final response = await app(sent);
        expect(response.headers.values('x-request-id'), ['req_7']);
      });
    }

    test('the id replaces an X-Request-Id of the handler', () async {
      final response = await app(request(HttpMethod.get, '/notes/n1'));
      expect(response.headers.values('X-Request-Id'), ['req_7']);
    });
  });

  group('HEAD', () {
    test('a GET has the body', () async {
      final response = await app(request(HttpMethod.get, '/notes/n1'));
      expect(jsonDecode(utf8.decode(response.body.bytes!)), {'text': 'n1'});
    });

    test('a HEAD has the status and the length of the GET, but no body', () async {
      final get = await app(request(HttpMethod.get, '/notes/n1'));
      final response = await app(request(HttpMethod.head, '/notes/n1'));
      expect((response.status, response.body.bytes), (200, null));
      expect(await response.body.stream!.isEmpty, isTrue);
      expect(response.body.length, get.body.bytes!.length);
    });

    test('a HEAD has the headers of the GET', () async {
      final response = await app(request(HttpMethod.head, '/notes/n1'));
      expect(response.body.contentType, 'application/json');
      expect(response.headers.first('vary'), 'Accept');
    });

    test('a HEAD that gives a problem has no body, but keeps the problem content type', () async {
      final response = await app(request(HttpMethod.head, '/orders/1'));
      expect(response.status, 404);
      expect(await response.body.stream!.isEmpty, isTrue);
      expect(response.body.contentType, 'application/problem+json');
    });

    test('the trace of a HEAD is the trace of the GET', () async {
      final get = (await app.handle(request(HttpMethod.get, '/notes/n1'))).trace;
      final head = (await app.handle(request(HttpMethod.head, '/notes/n1'))).trace;
      expect((head.terminalNode, head.status), (get.terminalNode, get.status));
    });
  });
}
