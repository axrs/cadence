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
      expect([for (var i = 0; i < 3; i++) await mk.reply(Find('$i'))], ['twice', 'twice', 'then']);
    });

    test('a null count agrees each time', () async {
      final mk = MkQueue<StoreCall, String>()..next(const MkReply.value('always'), count: null);
      expect([for (var i = 0; i < 5; i++) await mk.reply(Find('$i'))], List.filled(5, 'always'));
    });

    test('a count of 0 or less never agrees', () async {
      final mk = MkQueue<StoreCall, String>(onNoMatch: MkNoMatch.throwStateError)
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
        final mk = MkQueue<StoreCall, Checked<void>>(onNoMatch: MkNoMatch.throwStateError);
        await expectLater(mk.reply(Find('7')), throwsStateError);
      });

      test('a used answer does not agree again', () async {
        final mk = MkQueue<StoreCall, Checked<String>>()..next(const MkReply.value(Pass('once')));
        expect((await mk.reply(Find('1'))).valueOrNull, 'once');
        expect((await mk.reply(Find('2'))).isFail, isTrue);
      });
    });

    test('a condition that throws is the same as no match, and names the answer', () async {
      final mk = MkQueue<StoreCall, Checked<String>>()
        ..next(const MkReply.value(Pass('x')), condition: predicate<StoreCall>((_) => throw StateError('boom')))
        ..next(const MkReply.value(Pass('y')));
      final issue = (await mk.reply(Find('1'))).issuesOrNull!.single;
      expect((issue.kind as Unexpected).error.toString(), contains('The condition of answer #1 failed'));
    });

    test('a condition that throws does not use the answer', () async {
      var calls = 0;
      final mk = MkQueue<StoreCall, String>(onNoMatch: MkNoMatch.throwStateError)
        ..next(
          const MkReply.value('x'),
          condition: predicate<StoreCall>((_) => calls++ == 0 ? throw StateError('boom') : true),
        );
      await expectLater(mk.reply(Find('1')), throwsStateError);
      expect(await mk.reply(Find('2')), 'x');
    });
  });
}
