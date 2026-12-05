import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_test/uploads.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

/// The dependencies of the test app: the store only.
typedef Deps = LocalDiskUploadStore;

final secret = List.generate(32, (i) => i);
final png = [0x89, 0x50, 0x4e, 0x47, 1, 2, 3, 4];

/// The permission bits of the file or the directory at [path] on POSIX, for example `0x1c0` for `0700`.
int modeOf(String path) => FileStat.statSync(path).mode & 0x1ff;

/// The access rules of [path] on Windows, as `icacls` writes them.
String rulesOf(String path) => '${Process.runSync('icacls', [path]).stdout}';

/// A `LocalDiskUploadStore` in a new temporary directory, in the conformance suite.
///
/// A send takes the bytes through the ticket check of the store, as the route of the store does.
final class LocalDiskUploadStoreUnderTest implements UploadStoreUnderTest {
  LocalDiskUploadStoreUnderTest._(this._temporary, this.store);

  /// Makes a store in a new temporary directory.
  static Future<LocalDiskUploadStoreUnderTest> create() async {
    final temporary = await Directory.systemTemp.createTemp('cadence_uploads_');
    final created = await LocalDiskUploadStore.create(
      directory: '${temporary.path}/uploads',
      secret: secret,
      baseUri: Uri.parse('http://localhost:8080'),
    );
    return LocalDiskUploadStoreUnderTest._(temporary, (created as Pass<LocalDiskUploadStore>).value);
  }

  final Directory _temporary;

  @override
  final LocalDiskUploadStore store;

  @override
  Future<void> send(UploadTicket ticket, List<int> bytes) async {
    final upload = (await store.ticketOf(ticket.uploadId, ticket.url)).valueOrNull!;
    expect(await store.take(upload, ticket.headers['content-type'], bytes), isPass());
  }

  @override
  Future<void> close() => _temporary.delete(recursive: true);
}

void main() {
  runUploadStoreConformance('LocalDiskUploadStore', LocalDiskUploadStoreUnderTest.create);

  late Directory temporary;
  late MkClock clock;
  late LocalDiskUploadStore store;
  late Uploads<Deps> uploads;
  late MkApp<Deps> app;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('cadence_uploads_');
    clock = MkClock(DateTime.utc(2026, 12, 9, 10));
    final created = await LocalDiskUploadStore.create(
      directory: '${temporary.path}/operator/uploads',
      secret: secret,
      baseUri: Uri.parse('http://localhost:8080'),
      clock: clock.now,
    );
    store = (created as Pass<LocalDiskUploadStore>).value;
    uploads = Uploads<Deps>(
      store: (deps) => deps,
      purposes: const UploadPurposes({
        'image': UploadPurpose(types: {'image/png'}, maxBytes: 100),
        'table': UploadPurpose(types: {'text/csv'}, maxBytes: 100),
      }),
      clock: clock.now,
    );
    app = MkApp<Deps>(
      routes: [...uploads.routes, store.route<Deps>()],
      deps: store,
      authenticator: MkAuthenticator.as('ann'),
      interceptors: [store.interceptor<Deps>()],
      // The route of the local store is for development only.
      security: const SecurityPolicy.strict(environment: .local),
    );
  });

  tearDown(() => temporary.delete(recursive: true));

  Future<Uri> ticket({String? sha}) async {
    final res = await app.send(
      MkRequest.post(
        '/uploads',
        data: {'purpose': 'image', 'contentType': 'image/png', 'size': png.length, 'sha256': ?sha},
      ),
    );
    return Uri.parse((res.data! as Map<String, Object?>)['url']! as String);
  }

  Future<MkResponse> put(Uri url, {String type = 'image/png', List<int>? bytes}) => app.send(
    MkRequest(HttpMethod.put, '${url.path}?${url.query}').contentType(type).raw(bytes ?? png),
  );

  test('the operator chooses the directory, and only the user of the process can open the store', () async {
    final root = '${temporary.path}/operator/uploads';
    for (final name in ['records', 'objects', 'tmp']) {
      final path = '$root/$name';
      expect(Directory(path).existsSync(), isTrue);
      if (Platform.isWindows) {
        final rules = rulesOf(path);
        expect(rules, contains(Platform.environment['USERNAME']));
        expect(rules, isNot(contains(RegExp('Everyone|BUILTIN\\\\Users|Authenticated Users'))));
      } else {
        expect(modeOf(path), 0x1c0, reason: '$path must be 0700');
      }
    }
  });

  test('a record that cannot be read gives an internal issue, with no path for the client', () async {
    File('${temporary.path}/operator/uploads/records/upl_bad.json').writeAsStringSync('{not json');
    final found = await store.find(const UploadId('upl_bad'));
    expect(found, isFail(hasIssue(code: 'cadence.unexpected')));
    expect(found.issuesOrNull!.single.hint, isNull);
    expect(found.issuesOrNull!.single.kind.visibility, Visibility.internal);
  });

  test('a short secret gives a Fail and makes nothing', () async {
    final created = await LocalDiskUploadStore.create(
      directory: '${temporary.path}/other',
      secret: const [1, 2, 3],
      baseUri: Uri.parse('http://localhost:8080'),
    );
    expect(created, isFail(hasIssue(code: 'cadence.too_small')));
    expect(Directory('${temporary.path}/other').existsSync(), isFalse);
  });

  test('with no base URI the store gives a Fail, and the old name baseUrl still gives the base', () async {
    final none = await LocalDiskUploadStore.create(directory: '${temporary.path}/none', secret: secret);
    expect(none, isFail(hasIssue(code: 'cadence.required')));
    final old = await LocalDiskUploadStore.create(
      directory: '${temporary.path}/old',
      secret: secret,
      // The test checks the old name.
      // ignore: deprecated_member_use_from_same_package
      baseUrl: Uri.parse('http://localhost:9090'),
    );
    expect(old.valueOrNull?.baseUri, Uri.parse('http://localhost:9090'));
    expect(store.baseUri, Uri.parse('http://localhost:8080'));
  });

  test('the ticket flow works end to end, and each file is for the user of the process only', () async {
    final url = await ticket(sha: '${sha256.convert(png)}');
    expect(url.path, startsWith('/_uploads/upl_'));
    final id = url.pathSegments.last;
    expect(await put(url), hasStatus(200));
    expect(await app.send(MkRequest.post('/uploads/$id/complete')), hasData(containsPair('state', 'ready')));
    expect(await uploads.claim(UploadId(id), store, purpose: 'image', subject: 'ann'), isPass());

    final object = File('${store.directory.path}/objects/$id');
    final record = File('${store.directory.path}/records/$id.json');
    expect(object.readAsBytesSync(), png);
    expect(jsonDecode(record.readAsStringSync()), containsPair('state', 'claimed'));
    if (Platform.isWindows) {
      expect(rulesOf(object.path), isNot(contains(RegExp('Everyone|BUILTIN\\\\Users|Authenticated Users'))));
    } else {
      expect(modeOf(object.path), 0x180, reason: 'the bytes must be 0600');
      expect(modeOf(record.path), 0x180, reason: 'the record must be 0600');
    }
    expect(Directory('${store.directory.path}/tmp').listSync(), isEmpty);
  });

  test('a changed signature, an expired URL and a second PUT are refused', () async {
    final url = await ticket();
    final changed = url.replace(queryParameters: {...url.queryParameters, 'signature': '0' * 64});
    expect(
      await put(changed),
      hasProblem(status: 401, issues: contains(hasIssue(code: 'cadence.authentication_invalid'))),
    );
    final other = url.replace(path: '/_uploads/upl_other');
    expect(await put(other), hasStatus(401));

    expect(await put(url), hasStatus(200));
    expect(await put(url), hasStatus(404));

    final late = await ticket();
    clock.advance(const Duration(minutes: 16));
    expect(
      await put(late),
      hasProblem(status: 401, issues: contains(hasIssue(code: 'cadence.authentication_invalid'))),
    );
  });

  test('two PUTs at the same time: the store takes the bytes of one only', () async {
    final url = await ticket();
    final other = [0x89, 0x50, 0x4e, 0x47, 9, 9, 9, 9];
    final results = await Future.wait([put(url), put(url, bytes: other)]);
    expect([for (final res in results) res.status]..sort(), [200, 404]);
    final id = url.pathSegments.last;
    final kept = await File('${store.directory.path}/objects/$id').readAsBytes();
    expect(kept, results.first.status == 200 ? png : other);
  });

  test('a ticket URL whose query does not decode is refused, and the store does not throw', () async {
    final url = await ticket();
    final id = url.pathSegments.lastOrNull ?? '';
    final broken = Uri.parse('${url.path}?expires=1&signature=%FF');
    expect(
      await store.ticketOf(UploadId(id), broken),
      isFail(contains(hasIssue(code: 'cadence.authentication_invalid'))),
    );
    // The ticket check is the authentication of the route, so it comes before the parse of the query.
    expect(await put(broken), hasStatus(401));
  });

  test('a content type with parameters agrees with the same type of the ticket', () async {
    final res = await app.send(
      MkRequest.post(
        '/uploads',
        data: {'purpose': 'table', 'contentType': 'text/csv; charset=utf-8', 'size': 3},
      ),
    );
    expect(res, hasStatus(201), reason: '${res.data}');
    final url = Uri.parse((res.data! as Map<String, Object?>)['url']! as String);
    expect(await put(url, type: 'text/plain; charset=utf-8', bytes: utf8.encode('a,b')), hasStatus(415));
    final ok = await put(url, type: 'TEXT/CSV;charset=UTF-8', bytes: utf8.encode('a,b'));
    expect(ok, hasStatus(200), reason: '${ok.data}');
    final second = await app.send(
      MkRequest.post('/uploads', data: {'purpose': 'table', 'contentType': 'text/csv', 'size': 3}),
    );
    final id = Uri.parse((second.data! as Map<String, Object?>)['url']! as String).pathSegments.last;
    final record = (await store.find(UploadId(id))).valueOrNull!;
    final withParameters = Upload(
      id: record.id,
      purpose: record.purpose,
      subject: record.subject,
      contentType: 'text/csv; charset=utf-8',
      size: 3,
      createdAt: record.createdAt,
      expiresAt: record.expiresAt,
    );
    expect(await store.take(withParameters, 'text/csv', utf8.encode('a,b')), isPass());
  });

  test('bytes that do not agree with the ticket are refused, and the store keeps nothing', () async {
    final url = await ticket(sha: '${sha256.convert(png)}');
    final id = url.pathSegments.last;
    expect(await put(url, type: 'image/jpeg'), hasStatus(415));
    expect(await put(url, bytes: [...png, 9]), hasStatus(413));
    expect(await put(url, bytes: png.sublist(1)), hasProblem(issues: contains(hasIssue(code: 'cadence.inconsistent'))));
    expect(
      await put(url, bytes: List.filled(png.length, 0)),
      hasProblem(
        issues: contains(hasIssue(code: 'cadence.inconsistent', params: containsPair('rule', 'ticket_sha256'))),
      ),
    );
    expect(File('${store.directory.path}/objects/$id').existsSync(), isFalse);
    expect(await store.received(UploadId(id)), isPass(false));
  });

  test('the route is for development only', () {
    expect(store.route<Deps>().devOnly, isTrue);
  });
}
