import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The outgoing note. If [withCount] is `false`, the note has no `count` field.
Contract<Object?> noteContract({bool withCount = true}) => Contract<Object?>(
  name: 'OutgoingNote',
  schema: ObjectRule((f) {
    final title = f.required('title', const TextRule());
    if (withCount) f.optional('count', const Integer(min: 0));
    return f.build(() => title.value);
  }),
  toData: (value) => value,
);

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

Route<Object?, Object?> getNote({bool withCount = true}) => Route.of(
  Endpoint<String>(
    name: 'GetNote',
    method: HttpMethod.get,
    path: '/notes/:id',
    incoming: const RequestContract<String>(name: 'IncomingGetNote', read: readId),
    authentication: .none,
    responses: {200: ResponseSpec.of(noteContract(withCount: withCount))},
  ),
  (_) => throw StateError('The snapshot does not call a handler.'),
);

Route<Object?, Object?> archiveNote() => Route.of(
  const Endpoint<String>(
    name: 'ArchiveNote',
    method: HttpMethod.delete,
    path: '/notes/:id',
    incoming: RequestContract<String>(name: 'IncomingArchiveNote', read: readId),
    authentication: .none,
    responses: {
      204: ResponseSpec.empty(headers: {'etag'}),
    },
  ),
  (_) => throw StateError('The snapshot does not call a handler.'),
);

/// The description of the request of `readId`, with the contract [name].
Map<String, Object?> incomingDescription(String name) => {
  'name': name,
  'type': 'request',
  'constraints': {'body': 'none'},
  'children': {
    'path': {
      'type': 'object',
      'constraints': {
        'required': ['id'],
      },
      'children': {
        'id': {'type': 'string'},
      },
    },
  },
};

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
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('cadence_snapshots_');
    file = File('${dir.path}/v1.snapshot.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void check(List<Route<Object?, Object?>> routes, {bool? acceptBreaking}) =>
      expectContractSnapshots(routes, dir: dir.path, acceptBreaking: acceptBreaking ?? false);

  test('the snapshot keeps the method, the path, the request and the responses, in the sequence of the names', () {
    final snapshot = jsonDecode(contractSnapshot([getNote(), archiveNote()])) as Map<String, Object?>;
    expect(snapshot.keys, ['ArchiveNote', 'GetNote']);
    expect(snapshot['ArchiveNote'], {
      'method': 'DELETE',
      'path': '/notes/:id',
      'incoming': incomingDescription('IncomingArchiveNote'),
      'responses': {
        '204': {
          'headers': ['etag'],
        },
      },
    });
    final body = ((snapshot['GetNote']! as Map)['responses']! as Map)['200']! as Map;
    expect((body['body']! as Map)['name'], 'OutgoingNote');
  });

  test('the snapshot gives the Data of contractSnapshotData in the namespace', () {
    expect(
      jsonDecode(contractSnapshot([getNote()], namespace: 'shop')),
      jsonDecode(jsonEncode(contractSnapshotData([getNote()], namespace: 'shop'))),
    );
  });

  test('the snapshot keeps the rate limits of an endpoint, and has no key for an endpoint with no limits', () {
    final limited = Route.of(
      const Endpoint<String>(
        name: 'LimitedNote',
        method: HttpMethod.delete,
        path: '/limited/:id',
        incoming: RequestContract<String>(name: 'IncomingLimitedNote', read: readId),
        authentication: .none,
        responses: {204: ResponseSpec.empty()},
        rateLimits: [RateLimit.perIp(10, per: Duration(minutes: 1), name: 'per-ip')],
      ),
      (_) => throw StateError('The snapshot does not call a handler.'),
    );
    final snapshot = jsonDecode(contractSnapshot([limited, archiveNote()])) as Map<String, Object?>;
    expect((snapshot['LimitedNote']! as Map)['rateLimits'], [
      {'name': 'per-ip', 'key': 'ip', 'limit': 10, 'per': 60, 'algorithm': 'slidingWindow', 'kind': 'rate'},
    ]);
    expect(snapshot['ArchiveNote']! as Map, isNot(contains('rateLimits')));
  });

  test('with the effects, the snapshot keeps each outbox event in @events; an afterCommit route is not there', () {
    final archived = Contract<String>(
      name: 'NoteArchived',
      schema: ObjectRule((f) {
        final id = f.required('noteId', const TextRule());
        return f.build(() => id.value);
      }),
      toData: (id) => {'noteId': id},
    );
    final effects = EffectRegistry<Object?>([
      EffectRoute.outbox<String, Object?>(archived, handle: (e, ctx, _) async => Checked.ok),
      EffectRoute.afterCommit<int, Object?>(handle: (e, ctx, _) async => Checked.ok),
    ]);
    final snapshot = jsonDecode(contractSnapshot([getNote()], effects: effects)) as Map<String, Object?>;
    expect(snapshot.keys, ['GetNote', eventsKey]);
    expect((snapshot[eventsKey]! as Map).keys, ['NoteArchived']);
    expect(((snapshot[eventsKey]! as Map)['NoteArchived'] as Map)['name'], 'NoteArchived');
    expect(contractSnapshot([getNote()]), isNot(contains(eventsKey)), reason: 'no effects, no events');
  });

  test('if there is no snapshot, the check writes it and fails, and the next check passes', () {
    expect(failure(() => check([getNote()])), contains('there was no snapshot, so the check wrote'));
    expect(file.readAsStringSync(), contractSnapshot([getNote()]));
    check([getNote()]);
  });

  test('a breaking change fails the check, lists each change, and keeps the file', () {
    check([getNote()], acceptBreaking: true);
    final message = failure(() => check([getNote(withCount: false), archiveNote()]));
    expect(message, contains('1 breaking change(s) from'));
    expect(message, contains('  - removed /GetNote/responses/200/body/children/count (an outgoing field is gone)\n'));
    expect(message, contains('Changes that are not breaking:\n  - added /ArchiveNote (a new endpoint)\n'));
    expect(message, contains('CADENCE_ACCEPT_BREAKING=1'));
    expect(file.readAsStringSync(), contractSnapshot([getNote()]));
  });

  test('a snapshot of another namespace fails with a message about the namespace', () {
    final notFound = Route<Object?, Object?>.of(
      Endpoint<String>(
        name: 'GetNote',
        method: HttpMethod.get,
        path: '/notes/:id',
        incoming: const RequestContract<String>(name: 'IncomingGetNote', read: readId),
        authentication: .none,
        responses: {
          200: ResponseSpec.of(noteContract()),
          404: const ResponseSpec.problem(issues: {NotFound.info}),
        },
      ),
      (_) => throw StateError('The snapshot does not call a handler.'),
    );
    expectContractSnapshots([notFound], dir: dir.path, acceptBreaking: true);
    final message = failure(
      () => expectContractSnapshots([notFound], dir: dir.path, acceptBreaking: false, namespace: 'my_notes'),
    );
    expect(message, contains('has the codes of the namespace `cadence`, but the check uses the namespace `my_notes`'));
    expect(message, contains('expectAppSnapshots(app)'));
  });

  test('expectAppSnapshots reads the routes, the versions, the effects and the namespace of the app', () {
    final app = expectPass(
      App.build<String, Object?>(
        routes: [getNote()],
        root: 'root',
        work: const UnitOfWork.none(reason: 'a test'),
        namespace: 'my_notes',
      ),
    );
    expect(failure(() => expectAppSnapshots(app, dir: dir.path)), contains('there was no snapshot'));
    expect(file.readAsStringSync(), contractSnapshot(app.routes, namespace: 'my_notes'));
    expectAppSnapshots(app, dir: dir.path);
  });

  test('if all changes are not breaking, the check writes the snapshot and passes', () {
    check([getNote(withCount: false)], acceptBreaking: true);
    check([getNote(), archiveNote()]);
    expect(file.readAsStringSync(), contractSnapshot([getNote(), archiveNote()]));
  });

  test('a changed value gives the old value, the new value and the reason', () {
    file.writeAsStringSync(contractSnapshot([getNote()]).replaceFirst('"/notes/:id"', '"/notes/:noteId"'));
    expect(
      failure(() => check([getNote()])),
      contains('changed /GetNote/path: "/notes/:noteId" became "/notes/:id" (the route changed)'),
    );
  });

  test('acceptBreaking writes the snapshot again and passes', () {
    check([getNote()], acceptBreaking: true);
    check([getNote(withCount: false)], acceptBreaking: true);
    expect(file.readAsStringSync(), contractSnapshot([getNote(withCount: false)]));
    check([getNote(withCount: false)]);
  });

  test('a snapshot with CRLF line endings is the same snapshot', () {
    file.writeAsStringSync(contractSnapshot([getNote()]).replaceAll('\n', '\r\n'));
    check([getNote()]);
  });
}
