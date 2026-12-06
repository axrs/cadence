import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const key = 'a-key-of-thirty-two-bytes-or-more';
const old = 'an-old-key-of-thirty-two-bytes-or-more';

/// A clock that gives the time in [now], which a test can change.
final class FakeClock implements Clock {
  FakeClock(this.time);

  DateTime time;

  @override
  DateTime now() => time;
}

final start = DateTime.utc(2026, 12, 8);

Cursors cursors({
  List<String> keys = const [key],
  String endpoint = 'ListProducts',
  String version = '1',
  String? subject,
  Clock? clock,
}) => Cursors(
  PagingPolicy(keys: keys, expiry: const Duration(hours: 1)),
  endpoint: endpoint,
  version: version,
  subject: subject,
  clock: clock ?? FakeClock(start),
);

const query = 'sort=-createdAt';

String sign(Cursors cursors, {String query = query}) =>
    cursors.sign(query: query, direction: .forward, keys: const ['2026-12-01', 'prd_9']).valueOrNull!;

/// The code and the params of the issue of [checked].
String issueOf(Checked<Object?> checked) {
  final kind = checked.issuesOrNull!.single.kind;
  return '${kind.code} ${kind.params}';
}

enum ProductSort { createdAt }

typedef ListRequest = PageRequest<ProductSort>;

final listProducts = Endpoint<ListRequest>.get(
  '/products',
  name: 'ListProducts',
  incoming: RequestContract<ListRequest>(
    name: 'IncomingListProducts',
    read: (r) {
      final page = r.page(const Paging.cursor(sorts: ProductSort.values, defaultSort: '-createdAt', tieBreaker: 'id'));
      return r.build(() => page.value);
    },
  ),
  authentication: .optional,
  responses: {200: ResponseSpec.page(tag)},
);

const tag = Contract<String>(name: 'OutgoingTag', schema: TextRule(), toData: _toData);

Object? _toData(String value) => value;

/// Answers an empty page with the keys of the cursor in `x-keys`.
final class ListHandler extends ActionHandler<ListRequest> {
  const ListHandler();

  @override
  Future<Reply> handle(ListRequest incoming, RequestContext ctx) async => Reply.page(
    tag,
    Page(items: const [], request: incoming),
    headers: Headers.of({'x-keys': jsonEncode(incoming.cursor?.keys)}),
  );
}

/// Authenticates the subject of the header `x-subject`. A request with no header is anonymous.
final class SubjectAuthenticator implements Authenticator<String> {
  const SubjectAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String deps) async => switch (request.header('x-subject')) {
    final subject? => Authenticated(Identity(subject: subject, issuer: 'test', kind: .user)),
    null => const Anonymous(),
  };
}

Checked<App<String, String>> build({PagingPolicy paging = const PagingPolicy(keys: [key])}) =>
    App.build<String, String>(
      routes: [Route.of(listProducts, (_) => const ListHandler())],
      root: 'root',
      work: const UnitOfWork.none(reason: 'no store'),
      authenticator: const SubjectAuthenticator(),
      paging: paging,
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    );

Future<RawResponse> send(App<String, String> app, String cursor, {String? subject}) async {
  final handled = await app.handle(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri(path: '/products', queryParameters: {'cursor': cursor}),
      headers: Headers.of({'x-subject': ?subject}),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
    ),
  );
  return handled.response;
}

void main() {
  group('Cursors', () {
    test('verify gives the direction and the keys of a cursor that sign made', () {
      final signer = cursors();
      final text = sign(signer);
      final cursor = signer.verify(text, query: query).valueOrNull!;
      expect((cursor.direction, cursor.text), (PageDirection.forward, text));
      expect(cursor.keys, ['2026-12-01', 'prd_9']);
      expect(text, isNot(contains('=')), reason: 'the text is base64url with no padding');
    });

    group('InvalidCursor', () {
      final signer = cursors();
      final [payload, signature] = sign(signer).split('.');
      final other = sign(cursors(endpoint: 'Other')).split('.').first;

      for (final (name, text) in [
        ('a changed payload', '$other.$signature'),
        ('a changed signature', '$payload.${signature}A'),
        ('no signature', payload),
        ('three parts', 'a.b.c'),
        ('a text that is not base64url', '%%.%%'),
        ('an empty text', ''),
      ]) {
        test('is the issue of a cursor with $name', () {
          expect(issueOf(signer.verify(text, query: query)), 'cadence.invalid_cursor {}');
        });
      }
    });

    group('CursorMismatch', () {
      final text = sign(cursors(subject: 'usr_1'));

      for (final (name, signer, sentQuery, part) in [
        ('another endpoint', cursors(endpoint: 'ListOrders', subject: 'usr_1'), query, 'endpoint'),
        ('another version', cursors(version: '2', subject: 'usr_1'), query, 'version'),
        ('another query', cursors(subject: 'usr_1'), 'sort=name', 'query'),
        ('another subject', cursors(subject: 'usr_2'), query, 'query'),
        ('no subject', cursors(), query, 'query'),
      ]) {
        test('is the issue of a cursor of $name, at the part $part', () {
          expect(issueOf(signer.verify(text, query: sentQuery)), 'cadence.cursor_mismatch {part: $part}');
        });
      }
    });

    test('a cursor after its expiry is CursorExpired', () {
      final clock = FakeClock(start);
      final signer = cursors(clock: clock);
      final text = sign(signer);
      clock.time = start.add(const Duration(minutes: 59));
      expect(signer.verify(text, query: query), isA<Pass<Cursor>>());
      clock.time = start.add(const Duration(hours: 1));
      expect(issueOf(signer.verify(text, query: query)), 'cadence.cursor_expired {}');
    });

    test('each key verifies, and the first key signs', () {
      final before = sign(cursors(keys: [old]));
      final rotated = cursors(keys: [key, old]);
      expect(rotated.verify(before, query: query), isA<Pass<Cursor>>());
      expect(cursors(keys: [key]).verify(sign(rotated), query: query), isA<Pass<Cursor>>());
      expect(issueOf(cursors(keys: [key]).verify(before, query: query)), 'cadence.invalid_cursor {}');
    });

    test('with no key, sign fails and each cursor is InvalidCursor', () {
      final none = Cursors(const PagingPolicy.none(), endpoint: 'ListProducts', version: '1');
      expect(none.sign(query: query, direction: .backward, keys: const []), isA<Fail<String>>());
      expect(issueOf(none.verify(sign(cursors()), query: query)), 'cadence.invalid_cursor {}');
    });

    test('a key that JSON cannot write is a Fail, and sign does not throw', () {
      final signed = cursors().sign(query: query, direction: .forward, keys: [Object()]);
      expect(signed, isA<Fail<String>>());
    });
  });

  group('App.build(paging:)', () {
    test('a key with less than 32 bytes is a startup issue at /settings/paging', () {
      final issues = build(paging: const PagingPolicy(keys: [key, 'short'])).issuesOrNull!;
      expect(issues.map((issue) => (issue.code, issue.at.pointer)), [('cadence.too_small', '/settings/paging')]);
      expect('${issues.single.hint}', '${const Because('paging: the key 1 has 5 bytes. Give 32 bytes or more.')}');
    });

    group('the engine', () {
      late App<String, String> app;
      // The engine uses the clock of the system. Sign with it, so that the cursors are not expired.
      const now = Clock.system();
      setUp(() => app = build().valueOrNull!);

      test('reads the keys of a correct cursor', () async {
        final response = await send(app, sign(cursors(clock: now)));
        expect((response.status, response.headers.first('x-keys')), (200, '["2026-12-01","prd_9"]'));
      });

      test('verifies the cursor with the subject', () async {
        final forUser = sign(cursors(subject: 'usr_1', clock: now));
        expect((await send(app, forUser, subject: 'usr_1')).status, 200);
        expect((await send(app, forUser, subject: 'usr_2')).status, 422);
      });

      test('verifies the cursor with the version', () async {
        expect((await send(app, sign(cursors(version: '2', clock: now)))).status, 422);
      });

      test('refuses a forged cursor', () async {
        expect((await send(app, 'forged.cursor')).status, 422);
      });
    });

    test('with no keys, a route with paging is a startup issue', () {
      final issues = build(paging: const PagingPolicy.none()).issuesOrNull!;
      expect(issues.map((issue) => (issue.code, issue.at.pointer)), [('cadence.required', '/routes/ListProducts')]);
    });
  });
}
