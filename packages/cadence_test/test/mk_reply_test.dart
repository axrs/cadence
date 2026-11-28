import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final class Find {
  const Find(this.id);
  final String id;

  @override
  String toString() => 'Find($id)';
}

/// A mock that is not an `MkQueue`, but has `unused` and `describe()`, as the `MkWire` of treble.
final class OtherMock {
  OtherMock(this.unused);
  final int unused;
  String describe() => 'other report';
}

void main() {
  group('MkReply', () {
    test('pass gives a Pass of the type of the queue', () async {
      final mk = MkQueue<Find, Checked<int?>>()..next(MkReply.pass(7));
      final answer = await mk.reply(const Find('1'));
      expect(answer, isA<Pass<int?>>());
      expect(answer.valueOrNull, 7);
    });

    test('fail gives a Fail with one issue of the kind, the source and the path', () async {
      final mk = MkQueue<Find, Checked<String>>()
        ..next(
          MkReply.fail(
            const NotFound('product', id: 'p1'),
            source: .store,
            at: IssuePath.root / 'id',
          ),
        );
      final issue = (await mk.reply(const Find('p1'))).issuesOrNull!.single;
      expect((issue.code, issue.source, issue.at.pointer), ('cadence.not_found', IssueSource.store, '/id'));
    });

    test('later gives the value after the delay', () async {
      final mk = MkQueue<Find, String>()..next(const MkReply.later(Duration(milliseconds: 20), 'slow'));
      final watch = Stopwatch()..start();
      expect(await mk.reply(const Find('1')), 'slow');
      expect(watch.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 15)));
    });

    test('compute makes the value from the call', () async {
      final mk = MkQueue<Find, String>()..next(MkReply.compute((call) => 'got $call'), count: null);
      expect(await mk.reply(const Find('1')), 'got Find(1)');
      expect(await mk.reply(const Find('2')), 'got Find(2)');
    });

    test('compute can give a future', () async {
      final mk = MkQueue<Find, String>()..next(MkReply.compute((call) async => 'async $call'));
      expect(await mk.reply(const Find('1')), 'async Find(1)');
    });

    test('throws makes reply throw the error, and the call is recorded with no answer', () async {
      final mk = MkQueue<Find, String>()..next(MkReply.throws(StateError('boom')));
      await expectLater(mk.reply(const Find('1')), throwsStateError);
      expect(mk.unused, 0);
      expect(mk.take().valueOrNull?.toString(), 'Find(1)');
    });

    test('each kind has a short text in the report', () {
      final mk = MkQueue<Find, Checked<int>>()
        ..next(MkReply.pass(1))
        ..next(MkReply.fail(const NotFound('product')))
        ..next(const MkReply.later(Duration(milliseconds: 5), Pass(2)))
        ..next(MkReply.compute((_) => const Pass(3)))
        ..next(MkReply.throws(ArgumentError('x')));
      expect(
        mk.describe().split('\n').where((line) => line.startsWith('  #')).map((line) => line.split('] ').last),
        ['pass(1)', 'fail(cadence.not_found)', 'later(5 ms, Pass(2))', 'compute', 'throws(ArgumentError)'],
      );
    });
  });

  group('verifyAllUsed', () {
    test('passes if each answer is used, and a count of 0 does not count', () async {
      final mk = MkQueue<Find, String>()
        ..next(const MkReply.value('a'))
        ..next(const MkReply.value('never'), count: 0);
      await mk.reply(const Find('1'));
      expect(mk.verifyAllUsed(), isA<Pass<void>>());
    });

    test('fails with UnusedAnswers and the report', () async {
      final mk = MkQueue<Find, String>()..next(const MkReply.value('a'), count: 2);
      await mk.reply(const Find('1'));
      final issue = mk.verifyAllUsed().issuesOrNull!.single;
      expect((issue.code, issue.status), ('cadence_test.unused_answers', 500));
      final kind = issue.kind as UnusedAnswers;
      expect(kind.unused, 1);
      expect(kind.params, {'unused': 1});
      expect(kind.report, mk.describe());
      expect((issue.hint! as Because).reason, mk.describe());
    });
  });

  group('allAnswersUsed', () {
    test('matches a queue with no unused answers', () async {
      final mk = MkQueue<Find, String>()..next(const MkReply.value('a'));
      expect(mk, isNot(allAnswersUsed));
      await mk.reply(const Find('1'));
      expect(mk, allAnswersUsed);
    });

    test('the message of a failure has the report', () {
      final mk = MkQueue<Find, String>()..next(const MkReply.value('a'));
      final description = allAnswersUsed.describeMismatch(mk, StringDescription(), {}, false).toString();
      expect(description, 'did not give 1 answers:\n${mk.describe()}');
      expect(allAnswersUsed.describe(StringDescription()).toString(), 'a mock that gave each answer');
    });

    test('accepts any object with unused and describe()', () {
      expect(OtherMock(0), allAnswersUsed);
      expect(OtherMock(2), isNot(allAnswersUsed));
      expect(
        allAnswersUsed.describeMismatch(OtherMock(2), StringDescription(), {}, false).toString(),
        'did not give 2 answers:\nother report',
      );
    });

    test('does not match an object that is not a mock', () {
      expect('text', isNot(allAnswersUsed));
      expect(
        allAnswersUsed.describeMismatch('text', StringDescription(), {}, false).toString(),
        'is not a mock with unused and describe()',
      );
    });
  });
}
