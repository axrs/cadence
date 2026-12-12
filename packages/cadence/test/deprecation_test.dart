import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const v1 = ApiVersion.major(1);
const v2 = ApiVersion.major(2);

Checked<String> readNote(RequestReader r) {
  final old = r.query('old', const TextRule().deprecated());
  final body = r.body(
    ObjectRule((f) {
      final title = f.optional('title', const TextRule().deprecated(since: '2026-12', sunset: '2027-06-01'));
      final text = f.optional('text', const TextRule());
      final tags = f.optional(
        'tags',
        Many(
          ObjectRule((g) {
            final name = g.optional('name', const TextRule().deprecated(since: '2026-06-15'));
            return g.build(() => name.value);
          }),
        ),
      );
      return f.build(() => '${title.value}${text.value}${tags.value}');
    }),
  );
  return r.build(() => '${old.value}${body.value}');
}

/// Answers `204`.
final class SaveHandler extends ActionHandler<String> {
  const SaveHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

final policy = VersionPolicy(
  scheme: .major,
  versions: [
    VersionInfo(
      v1,
      released: DateTime.utc(2020),
      deprecated: DateTime.utc(2026),
      sunset: DateTime.utc(2999, 6, 30),
      migrationGuide: Uri.parse('https://example.com/migrate-v2'),
    ),
    VersionInfo(v2, released: DateTime.utc(2021)),
  ],
  whenMissing: const MissingVersion.use(v2),
);

final app = App.build<String, String>(
  routes: [
    Route.of(
      const Endpoint<String>.post(
        '/notes',
        name: 'SaveNote',
        incoming: RequestContract<String>(name: 'IncomingSaveNote', read: readNote, body: .required),
        authentication: .none,
        idempotency: Idempotency.notApplicable(reason: 'a test'),
        responses: {204: ResponseSpec.empty()},
      ),
      (_) => const SaveHandler(),
    ),
  ],
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  versions: policy,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

Future<Handled> send(String target, {Object body = const {}}) => app.handle(
  RawRequest(
    method: HttpMethod.post,
    uri: Uri.parse(target),
    headers: Headers.of({'content-type': 'application/json'}),
    body: RequestBody.bytes(utf8.encode(jsonEncode(body))),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
);

List<Object?> notes(Handled handled) => [
  for (final step in handled.trace.steps)
    if (step case NoteRecorded(key: 'deprecated_used', :final value)) value,
];

int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

void main() {
  group('a deprecated version', () {
    test('gives Deprecation, Sunset and Link, and the note deprecated_used', () async {
      final handled = await send('/v1/notes');
      final headers = handled.response.headers;
      expect(handled.response.status, 204);
      expect(headers.first('deprecation'), '@${seconds(DateTime.utc(2026))}');
      expect(headers.first('sunset'), 'Sun, 30 Jun 2999 00:00:00 GMT');
      expect(headers.values('link'), ['<https://example.com/migrate-v2>; rel="deprecation"']);
      expect(notes(handled), [
        {
          'endpoint': 'SaveNote',
          'version': '1',
          'since': '2026-01-01T00:00:00.000Z',
          'sunset': '2999-06-30T00:00:00.000Z',
        },
      ]);
    });

    test('also gives the headers on a problem', () async {
      final handled = await send('/v1/nothing');
      expect(handled.response.status, 404);
      expect(handled.response.headers.first('deprecation'), '@${seconds(DateTime.utc(2026))}');
    });

    test('a version that is not deprecated gives no header', () async {
      final handled = await send('/v2/notes');
      expect(handled.response.headers.first('deprecation'), isNull);
      expect(handled.response.headers.first('sunset'), isNull);
      expect(notes(handled), isEmpty);
    });
  });

  group('a deprecated field', () {
    Future<Handled> useOld() => send(
      '/v2/notes?old=1',
      body: {
        'title': 'a',
        'text': 'b',
        'tags': [
          {'name': 'x'},
          <String, Object?>{},
        ],
      },
    );

    test('that the request uses gives the headers of the earliest deprecation', () async {
      final headers = (await useOld()).response.headers;
      expect(headers.first('deprecation'), '@${seconds(DateTime.utc(2026, 6, 15))}');
      expect(headers.first('sunset'), 'Tue, 01 Jun 2027 00:00:00 GMT');
      expect(headers.first('link'), isNull);
    });

    test('that the request uses gives a note for each use, with the field and its pattern', () async {
      final handled = await useOld();
      expect(notes(handled).map((note) => (note! as Map)['field']), ['/query/old', '/body/title', '/body/tags/0/name']);
      expect(notes(handled).map((note) => (note! as Map)['fieldPattern']), [
        '/query/old',
        '/body/title',
        '/body/tags/*/name',
      ]);
    });

    test('that the request does not use gives no header', () async {
      final handled = await send('/v2/notes', body: {'text': 'b'});
      expect(handled.response.headers.first('deprecation'), isNull);
      expect(notes(handled), isEmpty);
    });

    test('with no since gives the time of the request', () async {
      final before = seconds(DateTime.now());
      final handled = await send('/v2/notes?old=1');
      final value = int.parse(handled.response.headers.first('deprecation')!.substring(1));
      expect(value, inInclusiveRange(before, seconds(DateTime.now())));
    });
  });

  test('tryParseIsoDate reads a month, a day and a time, and gives null for other values', () {
    expect(tryParseIsoDate('2026-12'), DateTime.utc(2026, 12));
    expect(tryParseIsoDate('2027-06-01'), DateTime.utc(2027, 6));
    expect(tryParseIsoDate('2027-06-01T10:00:00Z'), DateTime.utc(2027, 6, 1, 10));
    expect(tryParseIsoDate('June'), isNull);
    expect(tryParseIsoDate(7), isNull);
  });

  test('hasDeprecatedField finds a deprecated field at any depth', () {
    expect(hasDeprecatedField(const RequestContract<String>(name: 'X', read: readNote).describe()), isTrue);
    expect(hasDeprecatedField(const TextRule().describe()), isFalse);
  });
}
