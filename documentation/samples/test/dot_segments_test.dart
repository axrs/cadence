import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/guides/security.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  final app = MkApp<NotesDeps>(
    routes: [...securedRoutes, objectRoute],
    dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
  );

  test('a path with a dot segment gets 400, also with no route', () async {
    for (final path in ['/notes/...', '/notes/..%5Cadmin', '/nothing/.../admin']) {
      final res = await app.send(MkRequest.get(path));
      expect(res, hasProblem(status: 400), reason: path);
      expect(
        res,
        hasIssue(code: 'cadence.malformed', pointer: '/path'),
        reason: path,
      );
      expect(res.trace, haltedAt(.hasDotSegments), reason: path);
    }
  });

  test('Dart removes .. before the engine, so the route of the result answers', () async {
    final res = await app.send(MkRequest.get('/objects/../notes/nte_1'));
    expect(res, hasStatus(200));
    expect(res.trace.endpoint, 'GetNote');
  });

  test('the route with allowDotSegments accepts a dot segment', () async {
    final res = await app.send(MkRequest.get('/objects/...'));
    expect(res, hasStatus(200));
    expect(res.data, {'text': 'the object ...'});
  });

  test('the secure defaults hold, and the route with the flag is not checked', () => expectSecureDefaults(app));
}

// #enddocregion test
