import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const withBody = RequestContract<String>(name: 'WithBody', read: readNothing, body: BodyRule.required);
const noBody = RequestContract<String>(name: 'NoBody', read: readNothing);

Route<Object?, String> route(
  String name,
  String path, {
  RequestContract<String> incoming = withBody,
  int? maxBodyBytes,
  Set<String>? consumes,
}) => Route.of(
  Endpoint<String>(
    name: name,
    method: HttpMethod.post,
    path: path,
    incoming: incoming,
    authentication: Authentication.none,
    idempotency: const Idempotency.notApplicable(reason: 'test'),
    maxBodyBytes: maxBodyBytes,
    consumes: consumes,
    responses: const {},
  ),
  (deps) => FakeHandler(deps),
);

final routes = [
  route('CreateProduct', '/products'),
  route('UploadImage', '/images', maxBodyBytes: 10, consumes: {'Application/JSON'}),
  route('Ping', '/ping', incoming: noBody),
];

App<String, String> app() => App.build<String, String>(
  routes: routes,
  root: 'root',
  security: const SecurityPolicy.strict(limits: RequestLimits.standard(bodyBytes: 20)),
  codecs: CodecRegistry(const [JsonCodec(), FormCodec()], fallback: const JsonCodec()),
).valueOrNull!;

RawRequest post(String path, RequestBody body, {String? contentType}) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse(path),
  headers: contentType == null ? const Headers.empty() : Headers.of({'content-type': contentType}),
  body: body,
  meta: const RequestMeta(requestId: 'req_1', source: 'test'),
);

/// A JSON text with [count] bytes, for example `"aaa"`.
RequestBody bytes(int count) => RequestBody.bytes(utf8.encode('"${'a' * (count - 2)}"'));

Map<Object?, Object?> issueOf(RawResponse response) =>
    ((jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List).single as Map;

/// The answers of the body nodes in the trace.
List<String> bodyNodes(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(
      :final node,
      :final answer,
    ) when node == Node.isContentTooLarge || node == Node.isContentTypeAccepted)
      '${node.wireName}:${answer.name}',
];

void main() {
  group('is_content_too_large', () {
    test('a body larger than the limit of the system gives 413 with the limit', () async {
      expect((await app().handle(post('/products', bytes(20), contentType: 'application/json'))).response.status, 204);
      final handled = await app().handle(post('/products', bytes(21), contentType: 'application/json'));
      expect(handled.response.status, 413);
      expect(issueOf(handled.response), containsPair('params', {'limit': 20}));
      expect(handled.trace.terminalNode, Node.isContentTooLarge);
      expect(bodyNodes(handled.trace), ['is_content_too_large:yes']);
    });

    test('the limit of the endpoint replaces the limit of the system', () async {
      final handled = await app().handle(post('/images', bytes(11), contentType: 'application/json'));
      expect(handled.response.status, 413);
      expect(issueOf(handled.response), containsPair('params', {'limit': 10}));
    });

    test('a stream uses its declared length', () async {
      final long = RequestBody.stream(Stream.value(utf8.encode('"${'a' * 28}"')), contentLength: 30);
      expect((await app().handle(post('/products', long, contentType: 'application/json'))).response.status, 413);
    });

    test('a stream with no length passes the node, and from_content gives 413 when it reads too much', () async {
      final small = RequestBody.stream(Stream.value(utf8.encode('"${'a' * 18}"')));
      expect((await app().handle(post('/products', small, contentType: 'application/json'))).response.status, 204);
      final large = RequestBody.stream(Stream.value(utf8.encode('"${'a' * 28}"')));
      final handled = await app().handle(post('/products', large, contentType: 'application/json'));
      expect((handled.response.status, handled.trace.terminalNode), (413, Node.fromContent));
      expect(bodyNodes(handled.trace), ['is_content_too_large:no', 'is_content_type_accepted:yes']);
    });

    test('the default limit of the app is 1 MB', () {
      expect(const RequestLimits.standard().bodyBytes, 1024 * 1024);
    });
  });

  group('is_content_type_accepted', () {
    test('a media type that a codec decodes passes, with its parameters', () async {
      final handled = await app().handle(post('/products', bytes(2), contentType: 'application/json; charset=utf-8'));
      expect(handled.response.status, 204);
      expect(bodyNodes(handled.trace), ['is_content_too_large:no', 'is_content_type_accepted:yes']);
    });

    test('a media type that no codec decodes gives 415 with the supported types', () async {
      final handled = await app().handle(post('/products', bytes(2), contentType: 'text/xml'));
      expect(handled.response.status, 415);
      expect(issueOf(handled.response)['params'], {
        'received': 'text/xml',
        'supported': ['application/json', 'application/*+json', 'application/x-www-form-urlencoded'],
      });
      expect(handled.trace.terminalNode, Node.isContentTypeAccepted);
    });

    test('a body with no Content-Type gives 415', () async {
      final handled = await app().handle(post('/products', bytes(2)));
      expect(handled.response.status, 415);
      expect(issueOf(handled.response)['code'], 'cadence.unsupported_media_type');
    });

    test('consumes limits the media types of the endpoint', () async {
      final form = await app().handle(post('/images', bytes(2), contentType: 'application/x-www-form-urlencoded'));
      expect(form.response.status, 415);
      expect(issueOf(form.response)['params'], {
        'received': 'application/x-www-form-urlencoded',
        'supported': ['application/json'],
      });
      expect((await app().handle(post('/images', bytes(2), contentType: 'application/json'))).response.status, 204);
    });

    test('a request with no body, or an endpoint with no body, skips the check, and the contract decides', () async {
      final empty = await app().handle(post('/products', RequestBody.empty(), contentType: 'text/xml'));
      expect(bodyNodes(empty.trace), ['is_content_too_large:no', 'is_content_type_accepted:skipped']);
      expect((empty.response.status, issueOf(empty.response)['code']), (400, 'cadence.required'));
      final ping = await app().handle(post('/ping', bytes(2), contentType: 'text/xml'));
      expect(bodyNodes(ping.trace).last, 'is_content_type_accepted:skipped');
      expect((ping.response.status, issueOf(ping.response)['code']), (400, 'cadence.unknown_field'));
    });
  });

  test('consumes with a media type that no codec decodes fails the build', () {
    final result = App.build<String, String>(
      routes: [
        ...routes,
        route('UploadPhoto', '/photos', consumes: {'image/png', 'application/json'}),
      ],
      root: 'root',
    );
    final issue = result.issuesOrNull!.errors.single;
    expect((issue.code, issue.at.pointer), ('cadence.unsupported_media_type', '/routes/UploadPhoto'));
    expect(
      (issue.hint! as Because).reason,
      'UploadPhoto: the route consumes image/png, but no codec of the app decodes it',
    );
  });
}
