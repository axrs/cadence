import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const v1 = ApiVersion.major(1);
const v2 = ApiVersion.major(2);
const v3 = ApiVersion.major(3);

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// Answers `204`.
final class NoteHandler extends ActionHandler<String> {
  const NoteHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

/// The version `1` is retired, `2` is released, and `3` is not released.
final policy = VersionPolicy(
  scheme: VersionScheme.major,
  versions: [
    VersionInfo(v1, released: DateTime.utc(2020), sunset: DateTime.utc(2021)),
    VersionInfo(v2, released: DateTime.utc(2021)),
    VersionInfo(v3, released: DateTime.utc(2999)),
  ],
  whenMissing: const MissingVersion.use(v2),
);

/// The outgoing note. If [withCount] is `false`, the note has no `count` field.
Contract<Object?> noteContract(String name, {bool withCount = true}) => Contract<Object?>(
  name: name,
  schema: ObjectRule((f) {
    final title = f.required('title', const TextRule());
    if (withCount) f.optional('count', const Integer(min: 0));
    return f.build(() => title());
  }),
  toData: (value) => value,
);

Route<Object?, Object?> getNote({bool withCount = true}) => Route.of(
  Endpoint<String>.get(
    '/note',
    name: 'GetNote',
    incoming: const RequestContract<String>(name: 'IncomingGetNote', read: readNothing),
    authentication: Authentication.none,
    responses: {
      200: ResponseSpec.byVersion([
        (v1, noteContract('OutgoingNoteV1')),
        (v2, noteContract('OutgoingNote', withCount: withCount)),
      ]),
    },
  ),
  (_) => throw StateError('The snapshot does not call a handler.'),
);

const pinNote = Endpoint<String>(
  name: 'PinNote',
  method: HttpMethod.post,
  path: '/note/pin',
  incoming: RequestContract<String>(name: 'IncomingPinNote', read: readNothing),
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
  versions: Versions.from(v2),
);

final pinRoute = Route<String, String>.of(pinNote, (_) => const NoteHandler());

/// The message of the failure of [body].
String failure(void Function() body) {
  try {
    body();
  } on TestFailure catch (failure) {
    return failure.message ?? '';
  }
  fail('the body did not fail the test');
}

void main() {
  group('MkRequest.version', () {
    String? accept(MkRequest request) => request.toRaw().valueOrNull!.headers.first('accept');

    test('puts the version in the place of each source', () {
      final request = MkRequest.get('/note?page=2');
      expect(request.version(v2, via: const VersionSource.path()).uri.toString(), '/v2/note?page=2');
      expect(request.version(v2, via: const VersionSource.header('api-version')).headers.first('api-version'), '2');
      expect(request.version(v2, via: const VersionSource.query('v')).uri.queryParametersAll, {
        'page': ['2'],
        'v': ['2'],
      });
      expect(accept(request.version(v2, via: const VersionSource.mediaTypeParam())), 'application/json; v=2');
      expect(
        accept(request.accept('application/cbor').version(v2, via: const VersionSource.mediaTypeParam(param: 'ver'))),
        'application/cbor; ver=2',
      );
      expect(
        accept(request.version(v2, via: const VersionSource.vendorMediaType(vendor: 'shop'))),
        'application/vnd.shop.v2+json',
      );
    });

    test('with no source, toRaw uses the first source of the policy', () {
      final request = MkRequest.get('/note').version(v3).header('x-trace', 't_1');
      expect(request.pendingVersion, v3);
      final raw = request.toRaw(versions: policy).valueOrNull!;
      expect(raw.uri.path, '/v3/note');
      expect(raw.headers.first('x-trace'), 't_1');
      final viaHeader = VersionPolicy(
        scheme: VersionScheme.major,
        versions: policy.versions,
        sources: const [VersionSource.header('api-version')],
      );
      expect(request.toRaw(versions: viaHeader).valueOrNull!.headers.first('api-version'), '3');
    });

    test('with no source and a policy with no source, toRaw gives Fail', () {
      final issues = MkRequest.get('/note').version(v2).toRaw().issuesOrNull!;
      expect((issues.single.code, issues.single.at.pointer), ('cadence.required', '/versions/sources'));
    });
  });

  group('MkApp', () {
    test('sends a request with a version through the first source of its policy', () async {
      final app = MkApp<String>(routes: [pinRoute], dependencies: 'deps', versions: policy);
      final res = await app.send(MkRequest.post('/note/pin').version(v3));
      expect(res, allOf(hasStatus(204), hasHeader('api-version', ['3'])));
    });
  });

  group('forEachVersion', () {
    final app = MkApp<String>(routes: [pinRoute], dependencies: 'deps', versions: policy);
    final seen = <String>[];

    forEachVersion(pinNote, versions: policy, (v, versioned) async {
      final request = versioned(MkRequest.post('/note/pin'));
      seen.add('$v ${request.uri} ${request.headers.first('api-version')}');
      expect(await app.send(request), allOf(hasStatus(204), hasHeader('api-version', ['$v'])));
    });

    forEachVersion(pinNote, versions: policy, via: const [VersionSource.header('api-version')], (v, versioned) async {
      seen.add('$v via the header');
    });

    forEachVersion(pinNote, versions: const VersionPolicy.single(), (v, versioned) async {
      seen.add('$v ${versioned(MkRequest.post('/note/pin')).uri}');
    });

    test('adds a test for each version of the endpoint and each source, with no retired version', () {
      expect(seen, [
        '2 /v2/note/pin null',
        '2 /note/pin 2',
        '3 /v3/note/pin null',
        '3 /note/pin 3',
        '2 via the header',
        '3 via the header',
      ]);
    });

    test('with a single version, adds no test for an endpoint that is not in the version 1', () {
      expect(seen.where((line) => line.startsWith('1 ')), isEmpty);
    });
  });

  group('expectContractSnapshots with versions', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('cadence_snapshots_'));
    tearDown(() => dir.deleteSync(recursive: true));

    final now = DateTime.utc(2026);
    final routes = [getNote(), pinRoute];

    void check(List<Route<Object?, Object?>> routes, {bool acceptBreaking = false}) => expectContractSnapshots(
      routes,
      versions: policy,
      dir: dir.path,
      acceptBreaking: acceptBreaking,
      now: now,
    );

    Map<String, Object?> read(String name) =>
        jsonDecode(File('${dir.path}/$name').readAsStringSync()) as Map<String, Object?>;

    String bodyName(Map<String, Object?> snapshot) =>
        ((((snapshot['GetNote']! as Map)['responses']! as Map)['200']! as Map)['body']! as Map)['name']! as String;

    test('keeps one snapshot for each version, with the endpoints and the contracts of the version', () {
      expect(failure(() => check(routes)), contains('there was no snapshot'));
      expect(read('v1.snapshot.json').keys, ['GetNote']);
      expect(read('v2.snapshot.json').keys, ['GetNote', 'PinNote']);
      expect(read('v3.snapshot.json').keys, ['GetNote', 'PinNote']);
      expect(bodyName(read('v1.snapshot.json')), 'OutgoingNoteV1');
      expect(bodyName(read('v2.snapshot.json')), 'OutgoingNote');
      check(routes);
    });

    test('a breaking change in a released version fails, also with acceptBreaking', () {
      check(routes, acceptBreaking: true);
      final message = failure(() => check([getNote(withCount: false), pinRoute], acceptBreaking: true));
      expect(message, contains('v2.snapshot.json'));
      expect(message, contains('The version 2 is released, so its snapshot is frozen.'));
      expect(message, isNot(contains('v3.snapshot.json')), reason: 'acceptBreaking writes the version 3');
      expect(message, isNot(contains('v1.snapshot.json')), reason: 'the version 1 did not change');
      expect(
        read('v3.snapshot.json'),
        jsonDecode(contractSnapshot([getNote(withCount: false), pinRoute], version: v3)),
      );
    });

    test('a breaking change in a version that is not released fails, and acceptBreaking accepts it', () {
      final unreleased = VersionPolicy(
        scheme: VersionScheme.major,
        versions: [VersionInfo(v2, released: DateTime.utc(2999))],
      );
      expectContractSnapshots(routes, versions: unreleased, dir: dir.path, acceptBreaking: true, now: now);
      final message = failure(
        () => expectContractSnapshots([getNote(withCount: false)], versions: unreleased, dir: dir.path, now: now),
      );
      expect(message, contains('CADENCE_ACCEPT_BREAKING=1'));
      expectContractSnapshots(
        [getNote(withCount: false)],
        versions: unreleased,
        dir: dir.path,
        acceptBreaking: true,
        now: now,
      );
    });
  });
}
