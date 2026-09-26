import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// Answers `204`. The response has the header `Vary: Accept`, as a response with a body has.
final class NoteHandler extends ActionHandler<String> {
  const NoteHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async =>
      Reply.noContent(headers: Headers.of({'vary': 'Accept'}));
}

const v1 = ApiVersion.major(1);
const v2 = ApiVersion.major(2);

VersionPolicy majors({
  List<VersionSource> sources = const [VersionSource.path(), VersionSource.header('api-version')],
  String? echoHeader = 'api-version',
}) => VersionPolicy(
  scheme: VersionScheme.major,
  versions: [
    VersionInfo(v1, released: DateTime.utc(2026)),
    VersionInfo(v2, released: DateTime.utc(2026, 6)),
  ],
  sources: sources,
  echoHeader: echoHeader,
);

Future<RawResponse> send(VersionPolicy versions, String target, {Map<String, Object> headers = const {}}) async {
  final app = App.build<String, String>(
    routes: [
      Route.of(
        const Endpoint<String>.get(
          '/note',
          name: 'GetNote',
          incoming: RequestContract<String>(name: 'IncomingGetNote', read: readNothing),
          authentication: Authentication.none,
          responses: {
            204: ResponseSpec.empty(headers: {'vary'}),
          },
        ),
        (_) => const NoteHandler(),
      ),
    ],
    root: 'root',
    work: const UnitOfWork.none(reason: 'no store'),
    versions: versions,
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;
  final handled = await app.handle(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse(target),
      headers: Headers.of(headers),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: 'req_1', source: 'test'),
    ),
  );
  return handled.response;
}

void main() {
  test('a response gives the version that answered, and Vary has the version header', () async {
    final response = await send(majors(), '/v2/note');
    expect(response.status, 204);
    expect(response.headers.first('api-version'), '2');
    expect(response.headers.values('vary'), ['Accept', 'api-version']);
  });

  test('a request with no version gets the version of whenMissing', () async {
    expect((await send(majors(), '/note')).headers.first('api-version'), '1');
  });

  test('a problem after the resolution has the version headers', () async {
    final response = await send(majors(), '/v2/nothing');
    expect(response.status, 404);
    expect(response.headers.first('api-version'), '2');
    expect(response.headers.values('vary'), ['Accept', 'api-version']);
  });

  test('a problem of the resolution has Vary, and no version', () async {
    final response = await send(majors(), '/v2/note', headers: {'api-version': '1'});
    expect(response.status, 400);
    expect(response.headers.first('api-version'), isNull);
    expect(response.headers.values('vary'), ['Accept', 'api-version']);
  });

  test('the dated scheme gives the version that answered, not the date of the request', () async {
    final policy = VersionPolicy(
      scheme: VersionScheme.dated,
      versions: [VersionInfo(const ApiVersion.dated(Date(2026, 6, 1)), released: DateTime.utc(2026, 6))],
      sources: const [VersionSource.header('api-version')],
      whenMissing: const MissingVersion.required(),
    );
    final response = await send(policy, '/note', headers: {'api-version': '2026-07-15'});
    expect(response.headers.first('api-version'), '2026-06-01');
  });

  test('a media type source adds Accept to Vary one time', () async {
    final policy = majors(sources: const [VersionSource.mediaTypeParam(), VersionSource.query('v')]);
    expect(policy.varyHeaders, ['Accept']);
    final response = await send(policy, '/note', headers: {'accept': 'application/json; v=2'});
    expect(response.headers.first('api-version'), '2');
    expect(response.headers.values('vary'), ['Accept']);
  });

  test('a path source and a query source add nothing to Vary', () async {
    final response = await send(majors(sources: const [VersionSource.path(), VersionSource.query('v')]), '/v2/note');
    expect(response.headers.values('vary'), ['Accept']);
  });

  test('with no echoHeader, the response does not give the version', () async {
    final response = await send(majors(echoHeader: null), '/v2/note');
    expect(response.headers.first('api-version'), isNull);
    expect(response.headers.values('vary'), ['Accept', 'api-version']);
  });

  test('VersionPolicy.single adds no header', () async {
    final response = await send(const VersionPolicy.single(), '/note');
    expect(response.headers.first('api-version'), isNull);
    expect(response.headers.values('vary'), ['Accept']);
  });
}
