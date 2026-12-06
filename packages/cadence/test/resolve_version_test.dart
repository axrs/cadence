import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Keeps the version of each request that it handles.
final class VersionHandler extends ActionHandler<String> {
  VersionHandler(this.seen);

  final List<ApiVersion> seen;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    seen.add(ctx.version);
    return const Reply.noContent();
  }
}

const v1 = ApiVersion.major(1);
const v2 = ApiVersion.major(2);

final majors = VersionPolicy(
  scheme: .major,
  versions: [
    VersionInfo(v1, released: DateTime.utc(2026), sunset: DateTime.utc(2099)),
    VersionInfo(v2, released: DateTime.utc(2026, 6)),
  ],
);

late List<ApiVersion> seen;

Checked<App<String, String>> build(VersionPolicy versions, {Clock clock = const Clock.system()}) =>
    App.build<String, String>(
      routes: [
        Route.of(
          const Endpoint<String>(
            name: 'GetNote',
            method: HttpMethod.get,
            path: '/notes/:id',
            incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
            authentication: .none,
            responses: {204: ResponseSpec.empty()},
          ),
          (_) => VersionHandler(seen),
        ),
      ],
      root: 'root',
      work: const UnitOfWork.none(reason: 'no store'),
      versions: versions,
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
      clock: clock,
    );

Future<Handled> send(
  VersionPolicy versions,
  String target, {
  Map<String, Object> headers = const {},
  Clock clock = const Clock.system(),
}) => build(versions, clock: clock).valueOrNull!.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse(target),
    headers: Headers.of(headers),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
);

Map<String, Object?> problemOf(Handled handled) =>
    jsonDecode(utf8.decode(handled.response.body.bytes!)) as Map<String, Object?>;

List<Map<String, Object?>> issuesOf(Handled handled) => [
  for (final issue in problemOf(handled)['issues']! as List) issue as Map<String, Object?>,
];

Answer? answerOf(Handled handled) =>
    handled.trace.steps.whereType<NodeVisited>().where((step) => step.node == .resolveVersion).firstOrNull?.answer;

Object? noteOf(Handled handled) =>
    handled.trace.steps.whereType<NoteRecorded>().where((step) => step.key == 'version').firstOrNull?.value;

/// The reasons of the problems of a policy with a duplicate version, a version of another scheme, a duplicate source
/// and a wrong path pattern.
const policyProblems = [
  'versions: the version 2 occurs more than one time.',
  'versions: the version 2026-01-01 is not in the scheme major.',
  'versions: whenMissing uses the version 1, which is not in the versions.',
  'versions: a source occurs more than one time.',
  'versions: the path pattern /api/v{version} must be one segment with one {version}, for example /v{version}.',
];

void main() {
  setUp(() => seen = []);

  test('the default policy gives the version 1, and does not visit the node', () async {
    final handled = await send(const VersionPolicy.single(), '/notes/n_1', headers: {'api-version': '2'});
    expect(handled.response.status, 204);
    expect(seen, [v1]);
    expect(answerOf(handled), isNull);
    expect((await send(const VersionPolicy.single(), '/v2/notes/n_1')).response.status, 404);
  });

  group('a request with a version', () {
    test('in the path gets the version, and the engine removes the segment before it matches the route', () async {
      final handled = await send(majors, '/v2/notes/n_1');
      expect(handled.response.status, 204);
      expect(seen, [v2]);
      expect(answerOf(handled), Answer.pass);
      expect(noteOf(handled), {'version': '2', 'source': 'path /v{version}'});
    });

    test('in the header gets the version', () async {
      final handled = await send(majors, '/notes/n_1', headers: {'Api-Version': '2'});
      expect(seen, [v2]);
      expect(noteOf(handled), {'version': '2', 'source': 'header api-version'});
    });

    test('in two sources that agree gets the version', () async {
      await send(majors, '/v2/notes/n_1', headers: {'api-version': '2'});
      expect(seen, [v2]);
    });

    test('in the path and in a header that comes first gets the version, and the path loses its segment', () async {
      final headerFirst = VersionPolicy(
        scheme: .major,
        versions: majors.versions,
        sources: const [VersionSource.header('api-version'), VersionSource.path()],
      );
      final handled = await send(headerFirst, '/v2/notes/n_1', headers: {'api-version': '2'});
      expect(handled.response.status, 204);
      expect(seen, [v2]);
    });

    test('in two sources that do not agree gets 400 with version_conflict', () async {
      final handled = await send(majors, '/v2/notes/n_1', headers: {'api-version': '1'});
      expect(handled.response.status, 400);
      expect(answerOf(handled), Answer.fail);
      expect(issuesOf(handled).single, containsPair('code', 'cadence.version_conflict'));
      expect(seen, isEmpty);
    });

    test('that is not a version gets 422 with invalid_format for each source', () async {
      final policy = VersionPolicy(
        scheme: .major,
        versions: majors.versions,
        sources: const [VersionSource.header('api-version'), VersionSource.query('v')],
      );
      final handled = await send(policy, '/notes/n_1?v=two', headers: {'api-version': 'x'});
      expect(handled.response.status, 422);
      expect(
        issuesOf(handled).map((issue) => (issue['code'], issue['pointer'])),
        [('cadence.invalid_format', '/header/api-version'), ('cadence.invalid_format', '/query/v')],
      );
    });

    test('that the app does not know gets 400 with unsupported_version', () async {
      final handled = await send(majors, '/v9/notes/n_1');
      expect(handled.response.status, 400);
      expect(issuesOf(handled).single, containsPair('code', 'cadence.unsupported_version'));
    });

    test('that the app does not know, or that is retired, gets the issue at its source', () async {
      Map<String, Object?> issue(Handled handled) => issuesOf(handled).single;
      final path = await send(majors, '/v9/notes/n_1');
      expect((issue(path)['source'], issue(path)['pointer']), ('path', '/path'));
      final header = await send(majors, '/notes/n_1', headers: {'api-version': '9'});
      expect((issue(header)['source'], issue(header)['pointer']), ('header', '/header/api-version'));
      final retired = VersionPolicy(
        scheme: .major,
        versions: [
          VersionInfo(v1, released: DateTime.utc(2020), sunset: DateTime.utc(2021)),
          VersionInfo(v2, released: DateTime.utc(2021)),
        ],
      );
      final gone = await send(retired, '/notes/n_1', headers: {'api-version': '1'});
      expect((issue(gone)['code'], issue(gone)['pointer']), ('cadence.version_retired', '/header/api-version'));
    });

    test('that is retired gets 410 with version_retired', () async {
      final policy = VersionPolicy(
        scheme: .major,
        versions: [
          VersionInfo(v1, released: DateTime.utc(2020), sunset: DateTime.utc(2021)),
          VersionInfo(v2, released: DateTime.utc(2021)),
        ],
      );
      final handled = await send(policy, '/v1/notes/n_1');
      expect(handled.response.status, 410);
      expect(issuesOf(handled).single, containsPair('code', 'cadence.version_retired'));
      expect((await send(policy, '/v2/notes/n_1')).response.status, 204);
    });

    test('the clock of the app decides if a version is retired', () async {
      final policy = VersionPolicy(
        scheme: .major,
        versions: [
          VersionInfo(v1, released: DateTime.utc(2026), sunset: DateTime.utc(2027, 4)),
          VersionInfo(v2, released: DateTime.utc(2026, 10)),
        ],
      );
      final before = await send(policy, '/v1/notes/n_1', clock: _At(DateTime.utc(2027, 3, 31)));
      expect(before.response.status, 204);
      final after = await send(policy, '/v1/notes/n_1', clock: _At(DateTime.utc(2027, 4)));
      expect(after.response.status, 410);
      expect(issuesOf(after).single, containsPair('code', 'cadence.version_retired'));
    });

    test('a retired version gets 410 with the Sunset and the Link to its migration guide', () async {
      final policy = VersionPolicy(
        scheme: .major,
        versions: [
          VersionInfo(
            v1,
            released: DateTime.utc(2020),
            deprecated: DateTime.utc(2020, 6),
            sunset: DateTime.utc(2021),
            migrationGuide: Uri.parse('https://example.com/migrate-v2'),
          ),
          VersionInfo(v2, released: DateTime.utc(2021)),
        ],
      );
      final handled = await send(policy, '/v1/notes/n_1');
      expect(handled.response.status, 410);
      expect(handled.response.headers.first('link'), '<https://example.com/migrate-v2>; rel="deprecation"');
      expect(handled.response.headers.first('sunset'), 'Fri, 01 Jan 2021 00:00:00 GMT');
      expect(handled.response.headers.first('deprecation'), '@${DateTime.utc(2020, 6).millisecondsSinceEpoch ~/ 1000}');
      expect(handled.response.headers.first('api-version'), isNull);
    });

    test('a path that only starts with v is not a version', () async {
      expect((await send(majors, '/videos/n_1')).response.status, 404);
    });
  });

  group('a request with no version', () {
    test('gets the version of MissingVersion.use', () async {
      final handled = await send(majors, '/notes/n_1');
      expect(seen, [v1]);
      expect(noteOf(handled), {'version': '1'});
    });

    test('gets 400 with version_required for MissingVersion.required', () async {
      final policy = VersionPolicy(
        scheme: .major,
        versions: majors.versions,
        whenMissing: const MissingVersion.required(),
      );
      final handled = await send(policy, '/notes/n_1');
      expect(handled.response.status, 400);
      expect(issuesOf(handled).single, containsPair('code', 'cadence.version_required'));
    });

    test('gets the latest released version for MissingVersion.latest', () async {
      final policy = VersionPolicy(
        scheme: .major,
        versions: [
          ...majors.versions,
          VersionInfo(const ApiVersion.major(3), released: DateTime.utc(2099)),
        ],
        whenMissing: const MissingVersion.latest(),
      );
      await send(policy, '/notes/n_1');
      expect(seen, [v2]);
    });

    test('gets the version of the function for MissingVersion.resolve, or 400 if it gives null', () async {
      final policy = VersionPolicy(
        scheme: .major,
        versions: majors.versions,
        whenMissing: MissingVersion.resolve((request) => request.header('x-pin') == '2' ? v2 : null),
      );
      await send(policy, '/notes/n_1', headers: {'x-pin': '2'});
      expect(seen, [v2]);
      expect((await send(policy, '/notes/n_1')).response.status, 400);
    });
  });

  group('the scheme dated', () {
    const june = ApiVersion.dated(Date(2026, 6, 1));
    final policy = VersionPolicy(
      scheme: .dated,
      versions: [
        VersionInfo(const ApiVersion.dated(Date(2026, 1, 1)), released: DateTime.utc(2026)),
        VersionInfo(june, released: DateTime.utc(2026, 6)),
      ],
      whenMissing: const MissingVersion.use(ApiVersion.dated(Date(2026, 1, 1))),
    );

    test('uses the latest version on or before the date', () async {
      final handled = await send(policy, '/notes/n_1', headers: {'api-version': '2026-07-15'});
      expect(seen, [june]);
      expect(noteOf(handled), {'version': '2026-06-01', 'source': 'header api-version', 'requested': '2026-07-15'});
    });

    test('gives 400 with unsupported_version for a date before the first version', () async {
      final handled = await send(policy, '/v2025-12-31/notes/n_1');
      expect(handled.response.status, 400);
      expect(issuesOf(handled).single, containsPair('code', 'cadence.unsupported_version'));
    });
  });

  test('App.build gives each problem of the policy', () {
    final policy = VersionPolicy(
      scheme: .major,
      versions: [
        VersionInfo(v2, released: DateTime.utc(2026)),
        VersionInfo(v2, released: DateTime.utc(2026)),
        VersionInfo(const ApiVersion.dated(Date(2026, 1, 1)), released: DateTime.utc(2026)),
      ],
      sources: const [
        VersionSource.path(pattern: '/api/v{version}'),
        VersionSource.header('a'),
        VersionSource.header('A'),
      ],
    );
    final issues = build(policy).issuesOrNull!;
    expect(issues.map((issue) => issue.pointer).toSet(), {'/settings/versions'});
    expect(issues.map((issue) => (issue.hint! as Because).reason), policyProblems);
  });
}

/// A clock at a fixed time.
final class _At implements Clock {
  const _At(this.time);

  final DateTime time;

  @override
  DateTime now() => time;
}
