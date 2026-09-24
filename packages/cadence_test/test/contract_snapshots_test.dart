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
    return f.build(() => title());
  }),
  toData: (value) => value,
);

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

Route<Object?, Object?> getNote({bool withCount = true}) => Route.of(
  Endpoint<String>(
    name: 'GetNote',
    method: HttpMethod.get,
    path: '/notes/:id',
    incoming: const RequestContract<String>(name: 'IncomingGetNote', read: readId),
    authentication: Authentication.none,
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
    authentication: Authentication.none,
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

  void check(List<Route<Object?, Object?>> routes, {bool? update}) =>
      expectContractSnapshots(routes, dir: dir.path, update: update ?? false);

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

  test('if there is no snapshot, the check writes it and fails, and the next check passes', () {
    expect(failure(() => check([getNote()])), contains('there was no snapshot, so the check wrote'));
    expect(file.readAsStringSync(), contractSnapshot([getNote()]));
    check([getNote()]);
  });

  test('a change fails the check and lists each change with its pointer', () {
    check([getNote()], update: true);
    final message = failure(() => check([getNote(withCount: false), archiveNote()]));
    expect(message, contains('2 change(s) from'));
    expect(message, contains('  - removed /GetNote/responses/200/body/children/count\n'));
    expect(message, contains('  - added /ArchiveNote\n'));
    expect(message, contains('CADENCE_UPDATE_SNAPSHOTS=1'));
  });

  test('a changed value gives the old value and the new value', () {
    file.writeAsStringSync(contractSnapshot([getNote()]).replaceFirst('"/notes/:id"', '"/notes/:noteId"'));
    expect(
      failure(() => check([getNote()])),
      contains('changed /GetNote/path: "/notes/:noteId" became "/notes/:id"'),
    );
  });

  test('update writes the snapshot again and passes', () {
    check([getNote()], update: true);
    check([getNote(withCount: false)], update: true);
    expect(file.readAsStringSync(), contractSnapshot([getNote(withCount: false)]));
    check([getNote(withCount: false)]);
  });

  test('a snapshot with CRLF line endings is the same snapshot', () {
    file.writeAsStringSync(contractSnapshot([getNote()]).replaceAll('\n', '\r\n'));
    check([getNote()]);
  });
}
