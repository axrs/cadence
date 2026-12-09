import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

sealed class StoreCall {}

final class Find extends StoreCall {
  Find(this.id);
  final String id;

  @override
  String toString() => 'Find($id)';
}

final class Save extends StoreCall {
  Save(this.id);
  final String id;

  @override
  String toString() => 'Save($id)';
}

Matcher findOf(String id) => isA<Find>().having((c) => c.id, 'id', id);

/// Gives the answers of [count] calls of [mk], one after the other.
Future<List<String>> replies(MkQueue<StoreCall, String> mk, int count) async {
  final answers = <String>[];
  for (var i = 0; i < count; i++) {
    answers.add(await mk.reply(Find('$i')));
  }
  return answers;
}

/// The report of a queue with an answer of each state, and a call with a condition that throws.
const describedScenario = '''
MkQueue<StoreCall, String> scenario: 6 answers (4 not used), 3 calls (1 with no match)
Answers:
  #1 [USED 1/1] value(used)
     when: <Instance of 'Save'>
  #2 [PARTLY USED 1/3] value(partly)
     when: <Instance of 'Find'>
  #3 [NOT USED 0/1] value(not used)
     when: <Instance of 'Find'> with `id`: '9'
  #4 [NEVER 0/0] value(never)
     when: anything
  #5 [NOT USED 0/any] value(any)
     when: <Instance of 'Find'> with `id`: 'x'
  #6 [NOT USED 0/1] value(broken)
     when: broken
Calls:
  1. Save(1) -> #1
  2. Find(2) -> #2
  3. Save(3) -> CONDITION FAILED: Bad state: boom''';

/// The steps that the verbose log writes, with no name of the queue.
const verboseSteps = [
  'added answer #1: value(save), count 1',
  "  when: <Instance of 'Save'>",
  'added answer #2: value(find), count 0 (from -1)',
  '  when: anything',
  'call #1: Save(1)',
  '  answer #1 matches: value(save), used 1/1',
  'call #2: Find(2)',
  '  answer #1 skipped: used 1/1',
  '  answer #2 skipped: count is 0',
  '  no answer matches',
  'take: Save(1), 0 left',
  'takeAll: no call got an answer that is anything',
];

void main() {
  group('MkQueue', () {
    test('gives the answers in the sequence of next', () async {
      final mk = MkQueue<StoreCall, String>()
        ..next(const MkReply.value('a'))
        ..next(const MkReply.value('b'));
      expect(await mk.reply(Find('1')), 'a');
      expect(await mk.reply(Find('2')), 'b');
    });

    test('the first answer whose condition matches wins', () async {
      final mk = MkQueue<StoreCall, String>()
        ..next(const MkReply.value('save'), condition: isA<Save>())
        ..next(const MkReply.value('find 2'), condition: findOf('2'))
        ..next(const MkReply.value('any find'), condition: isA<Find>());
      expect(await mk.reply(Find('1')), 'any find');
      expect(await mk.reply(Find('2')), 'find 2');
      expect(await mk.reply(Save('1')), 'save');
    });

    test('an answer agrees count times, then the next answer agrees', () async {
      final mk = MkQueue<StoreCall, String>()
        ..next(const MkReply.value('twice'), count: 2)
        ..next(const MkReply.value('then'));
      expect(await replies(mk, 3), ['twice', 'twice', 'then']);
    });

    test('a null count agrees each time', () async {
      final mk = MkQueue<StoreCall, String>()..next(const MkReply.value('always'), count: null);
      expect(await replies(mk, 5), List.filled(5, 'always'));
    });

    test('a count of 0 or less never agrees', () async {
      final mk = MkQueue<StoreCall, String>(onNoMatch: .throwStateError)
        ..next(const MkReply.value('zero'), count: 0)
        ..next(const MkReply.value('negative'), count: -2);
      await expectLater(mk.reply(Find('1')), throwsStateError);
    });

    group('no match', () {
      test('gives an internal Fail for a Checked answer type, and does not throw', () async {
        final mk = MkQueue<StoreCall, Checked<String?>>()..next(const MkReply.value(Pass('x')), condition: isA<Save>());
        final result = await mk.reply(Find('7'));
        final issue = result.issuesOrNull!.single;
        expect(issue.code, 'cadence.unexpected');
        expect(issue.status, 500);
        expect((issue.kind as Unexpected).error.toString(), contains('No answer matches the call: Find(7)'));
      });

      test('throws a StateError if the answer type cannot be a Fail', () async {
        final mk = MkQueue<StoreCall, String>();
        await expectLater(
          mk.reply(Find('7')),
          throwsA(isStateError.having((e) => e.message, 'message', 'No answer matches the call: Find(7)')),
        );
      });

      test('throwStateError throws also for a Checked answer type', () async {
        final mk = MkQueue<StoreCall, Checked<void>>(onNoMatch: .throwStateError);
        await expectLater(mk.reply(Find('7')), throwsStateError);
      });

      test('a used answer does not agree again', () async {
        final mk = MkQueue<StoreCall, Checked<String>>()..next(const MkReply.value(Pass('once')));
        expect((await mk.reply(Find('1'))).valueOrNull, 'once');
        expect((await mk.reply(Find('2'))).isFail, isTrue);
      });
    });

    test('a condition that throws does not agree, and the queue tries the next answer', () async {
      final mk = MkQueue<StoreCall, Checked<String>>()
        ..next(const MkReply.value(Pass('x')), condition: predicate<StoreCall>((_) => throw StateError('boom')))
        ..next(const MkReply.value(Pass('y')));
      expect((await mk.reply(Find('1'))).valueOrNull, 'y');
    });

    test('a condition that throws does not stop otherwise', () async {
      final mk = MkQueue<StoreCall, Checked<String>>(otherwise: const MkReply.value(Pass('fallback')))
        ..next(const MkReply.value(Pass('x')), condition: predicate<StoreCall>((_) => throw StateError('boom')));
      expect((await mk.reply(Find('1'))).valueOrNull, 'fallback');
    });

    test('with no match, the result names the condition that failed', () async {
      final mk = MkQueue<StoreCall, Checked<String>>()
        ..next(const MkReply.value(Pass('x')), condition: predicate<StoreCall>((_) => throw StateError('boom')));
      final issue = (await mk.reply(Find('1'))).issuesOrNull!.single;
      expect((issue.kind as Unexpected).error.toString(), contains('The condition of answer #1 failed'));
    });

    test('a condition that throws does not use the answer', () async {
      var calls = 0;
      final mk = MkQueue<StoreCall, String>(onNoMatch: .throwStateError)
        ..next(
          const MkReply.value('x'),
          condition: predicate<StoreCall>((_) => calls++ == 0 ? throw StateError('boom') : true),
        );
      await expectLater(mk.reply(Find('1')), throwsStateError);
      expect(await mk.reply(Find('2')), 'x');
    });
  });

  group('take', () {
    test('gives the recorded calls in the sequence of the calls, then a Fail', () async {
      final mk = MkQueue<StoreCall, String>()..next(const MkReply.value('x'), count: null);
      await mk.reply(Find('1'));
      await mk.reply(Save('2'));
      expect(mk.queries, 2);
      expect(mk.take().valueOrNull?.toString(), 'Find(1)');
      expect(mk.take().valueOrNull?.toString(), 'Save(2)');
      final issue = mk.take().issuesOrNull!.single;
      expect(issue.code, 'cadence.not_found');
      expect((issue.hint! as Because).reason, 'No recorded call got an answer that is anything.');
    });

    test('with answer, gives the first call whose answer matches', () async {
      final mk = MkQueue<StoreCall, Checked<String>>()
        ..next(const MkReply.value(Pass('found')))
        ..next(MkReply.value(Fail(Issues.single(const NotFound('thing')))));
      await mk.reply(Find('1'));
      await mk.reply(Find('2'));
      expect(mk.take(answer: isA<Fail<Object?>>()).valueOrNull?.toString(), 'Find(2)');
      expect(mk.take(answer: isA<Fail<Object?>>()).isFail, isTrue);
      expect(mk.take().valueOrNull?.toString(), 'Find(1)');
    });

    test('a call with no answer is not recorded', () async {
      final mk = MkQueue<StoreCall, Checked<String>>();
      await mk.reply(Find('1'));
      expect(mk.queries, 0);
      expect(mk.take().isFail, isTrue);
    });

    test('a matcher that throws does not match', () async {
      final mk = MkQueue<StoreCall, String>()..next(const MkReply.value('x'));
      await mk.reply(Find('1'));
      expect(mk.take(answer: predicate<Object?>((_) => throw StateError('boom'))).isFail, isTrue);
      expect(mk.queries, 1);
    });
  });

  group('takeAll', () {
    test('removes all calls whose answers match, in the sequence of the calls', () async {
      final mk = MkQueue<StoreCall, String>()
        ..next(const MkReply.value('a'), condition: isA<Find>(), count: null)
        ..next(const MkReply.value('b'), condition: isA<Save>(), count: null);
      await mk.reply(Find('1'));
      await mk.reply(Save('2'));
      await mk.reply(Find('3'));
      expect(mk.takeAll(answer: equals('a')).valueOrNull?.toString(), '[Find(1), Find(3)]');
      expect(mk.takeAll(answer: equals('a')).isFail, isTrue);
      expect(mk.takeAll().valueOrNull?.toString(), '[Save(2)]');
      expect(mk.queries, 0);
    });
  });

  group('unused', () {
    test('counts the uses that are left, and an answer with no limit until its first use', () async {
      final mk = MkQueue<StoreCall, String>()
        ..next(const MkReply.value('a'), count: 2)
        ..next(const MkReply.value('never'), count: 0)
        ..next(const MkReply.value('any'), count: null);
      expect(mk.unused, 3);
      await mk.reply(Find('1'));
      expect(mk.unused, 2);
      await mk.reply(Find('2'));
      await mk.reply(Find('3'));
      expect(mk.unused, 0);
    });
  });

  group('describe', () {
    test('a queue with nothing', () {
      expect(MkQueue<StoreCall, String>().describe(), '''
MkQueue<StoreCall, String> scenario: 0 answers (0 not used), 0 calls (0 with no match)
Answers:
  (none)
Calls:
  (none)''');
    });

    test('gives the state of each answer and the answer of each call', () async {
      final mk = MkQueue<StoreCall, String>()
        ..next(const MkReply.value('used'), condition: isA<Save>())
        ..next(const MkReply.value('partly'), condition: isA<Find>(), count: 3)
        ..next(const MkReply.value('not used'), condition: findOf('9'))
        ..next(const MkReply.value('never'), count: 0)
        ..next(const MkReply.value('any'), condition: findOf('x'), count: null)
        ..next(
          const MkReply.value('broken'),
          condition: predicate<StoreCall>((call) => call is Save ? throw StateError('boom') : false, 'broken'),
        );
      await mk.reply(Save('1'));
      await mk.reply(Find('2'));
      await expectLater(mk.reply(Save('3')), throwsStateError);
      expect(mk.describe(), describedScenario);
    });

    test('debugPrint writes the report to the log', () {
      final lines = <String>[];
      final mk = MkQueue<StoreCall, String>()..debugPrint(log: lines.add);
      expect(lines, [mk.describe()]);
    });
  });

  group('verboseLog', () {
    test('writes each step, with the name of the queue', () async {
      final lines = <String>[];
      final mk = MkQueue<StoreCall, String>(verboseLog: lines.add)
        ..next(const MkReply.value('save'), condition: isA<Save>())
        ..next(const MkReply.value('find'), count: -1);
      await mk.reply(Save('1'));
      await mk.reply(Find('2')).then((_) {}, onError: (_) {});
      mk
        ..take()
        ..takeAll();
      expect(lines.map((line) => line.replaceFirst('[MkQueue<StoreCall, String>] ', '')), verboseSteps);
      expect(lines.every((line) => line.startsWith('[MkQueue<StoreCall, String>] ')), isTrue);
    });

    test('a queue with no log does not make the messages', () async {
      final mk = MkQueue<StoreCall, String>()..next(const MkReply.value('x'));
      expect(await mk.reply(Find('1')), 'x');
      expect(mk.verboseLog, isNull);
    });
  });

  group('otherwise', () {
    test('answers the calls that no answer agrees with, and take sees them', () async {
      final mk = MkQueue<StoreCall, String>(otherwise: const MkReply.value('default'))
        ..next(const MkReply.value('a'), condition: findOf('1'));
      expect(await mk.reply(Save('2')), 'default');
      expect(await mk.reply(Find('1')), 'a');
      expect(await mk.reply(Find('1')), 'default');
      expect(mk.unused, 0);
      expect(mk.takeAll(answer: equals('default')).valueOrNull?.map((call) => '$call'), ['Save(2)', 'Find(1)']);
    });

    test('describe shows the otherwise answer and does not count its calls as no match', () async {
      final mk = MkQueue<StoreCall, String>(otherwise: const MkReply.value('default'));
      await mk.reply(Find('1'));
      final report = mk.describe();
      expect(report, contains('1 call (0 with no match)'));
      expect(report, contains('  otherwise: value(default)'));
      expect(report, contains('1. Find(1) -> OTHERWISE value(default)'));
    });
  });
}
