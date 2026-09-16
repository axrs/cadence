import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<int> fail(String code) => Fail(Issues.of(Issue(code)));

void main() {
  group('mapIssues', () {
    test('changes the issues of a Fail', () {
      final changed = fail('a').mapIssues((issues) => Issues.of(const Issue('b'), issues));
      expect(changed.issuesOrNull!.map((i) => i.code), ['b', 'a']);
    });

    test('keeps a Pass and does not call the function', () {
      var calls = 0;
      final kept = const Pass(1).mapIssues((issues) {
        calls++;
        return issues;
      });
      expect(kept.valueOrNull, 1);
      expect(calls, 0);
    });
  });

  group('recover', () {
    test('changes an expected issue into a value', () async {
      final recovered = await fail('cadence.not_found').recover(
        (issues) => issues.first.code == 'cadence.not_found' ? const Pass(0) : Fail(issues),
      );
      expect(recovered.valueOrNull, 0);
    });

    test('can keep the issues', () async {
      final kept = await fail('other').recover(Fail.new);
      expect(kept.issuesOrNull!.single.code, 'other');
    });

    test('accepts an asynchronous function', () async {
      final recovered = await fail('a').recover((_) async => const Pass(3));
      expect(recovered.valueOrNull, 3);
    });

    test('keeps a Pass and does not call the function', () async {
      var calls = 0;
      final kept = await const Pass(1).recover((issues) {
        calls++;
        return Fail(issues);
      });
      expect(kept.valueOrNull, 1);
      expect(calls, 0);
    });
  });

  group('guard', () {
    test('gives a Pass with the value of the body', () {
      expect(Checked.guard(() => 42).valueOrNull, 42);
    });

    test('changes an exception into a Fail with the cause and the stack trace', () {
      final error = StateError('broken');
      final checked = Checked.guard<int>(() => throw error);

      final issue = checked.issuesOrNull!.single;
      expect(issue.code, Checked.unexpectedCode);
      expect(issue.cause, same(error));
      expect(issue.stackTrace, isNotNull);
    });

    test('changes an Error into a Fail too', () {
      final checked = Checked.guard<int>(() => <int>[].first);
      expect(checked.issuesOrNull!.single.cause, isA<StateError>());
    });

    test('changes a thrown value that is not an exception into a Fail', () {
      // ignore: only_throw_errors
      final checked = Checked.guard<int>(() => throw 'text');
      expect(checked.issuesOrNull!.single.cause, 'text');
    });
  });

  group('guardAsync', () {
    test('gives a Pass with the value of the future', () async {
      expect((await Checked.guardAsync(() async => 42)).valueOrNull, 42);
    });

    test('changes a future that completes with an error into a Fail', () async {
      final checked = await Checked.guardAsync<int>(() => Future.error(const FormatException('bad')));
      expect(checked.issuesOrNull!.single.cause, isA<FormatException>());
      expect(checked.issuesOrNull!.single.code, Checked.unexpectedCode);
    });

    test('changes an exception before the future into a Fail', () async {
      final checked = await Checked.guardAsync<int>(() => throw ArgumentError('early'));
      expect(checked.issuesOrNull!.single.cause, isA<ArgumentError>());
    });

    test('changes an error after an await into a Fail', () async {
      final checked = await Checked.guardAsync<int>(() async {
        await Future<void>.delayed(Duration.zero);
        throw StateError('late');
      });
      expect(checked.issuesOrNull!.single.cause, isA<StateError>());
    });
  });
}
