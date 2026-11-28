import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/test_issue.dart';

Checked<int> fail(String code, [List<String> more = const []]) =>
    Fail(Issues.of(issue(code), rest: [for (final c in more) issue(c)]));

List<String> codes(Checked<Object?> checked) => checked.issuesOrNull!.map((i) => i.code).toList();

void main() {
  group('flatMap', () {
    test('starts an asynchronous operation with the value of a Pass', () async {
      final checked = await const Pass(2).flatMap((v) async => Pass(v * 3));
      expect(checked.valueOrNull, 6);
    });

    test('accepts a synchronous function', () async {
      expect((await const Pass(2).flatMap((v) => Pass('$v'))).valueOrNull, '2');
    });

    test('keeps a Fail and does not call the function', () async {
      var calls = 0;
      final checked = await fail('a').flatMap((v) async {
        calls++;
        return Pass(v);
      });
      expect(codes(checked), ['a']);
      expect(calls, 0);
    });
  });

  group('FutureChecked', () {
    Future<Checked<int>> passLater(int v) async => Pass(v);
    Future<Checked<int>> failLater(String code) async => fail(code);

    test('chains operations without an inner await', () async {
      final checked = await passLater(
        2,
      ).map((v) => v + 1).andThen((v) => Pass(v * 2)).flatMap((v) async => Pass('$v'));
      expect(checked.valueOrNull, '6');
    });

    test('a Fail goes through the chain unchanged', () async {
      final checked = await failLater('a').map((v) => v + 1).andThen(Pass.new).flatMap((v) async => Pass(v));
      expect(codes(checked), ['a']);
    });

    test('mapIssues and recover', () async {
      final mapped = await failLater('a').mapIssues((issues) => issues + Issues.of(issue('b')));
      expect(codes(mapped), ['a', 'b']);
      expect((await failLater('a').recover((_) => const Pass(9))).valueOrNull, 9);
    });

    test('valueOr and fold', () async {
      expect(await passLater(1).valueOr(0), 1);
      expect(await failLater('a').valueOr(0), 0);
      expect(await failLater('a').fold(pass: (v) => 'pass', fail: (i) => 'fail ${i.length}'), 'fail 1');
    });
  });

  group('Issues +', () {
    test('keeps the order: these issues first, then the other issues', () {
      final issues = Issues.of(issue('a'), rest: [issue('b')]) + Issues.of(issue('c'));
      expect(issues.map((i) => i.code), ['a', 'b', 'c']);
    });
  });

  group('both', () {
    test('gives both values when both pass', () {
      expect(Checked.both(const Pass(1), const Pass('x')).valueOrNull, (1, 'x'));
    });

    test('collects the issues of both, the first argument first', () {
      expect(codes(Checked.both(fail('a'), fail('b'))), ['a', 'b']);
      expect(codes(Checked.both(const Pass(1), fail('b'))), ['b']);
      expect(codes(Checked.both(fail('a'), const Pass(1))), ['a']);
    });
  });

  group('all', () {
    test('gives all values in order when all pass', () {
      expect(Checked.all([const Pass(1), const Pass(2), const Pass(3)]).valueOrNull, [1, 2, 3]);
    });

    test('collects every issue of every Fail, in order', () {
      expect(
        codes(
          Checked.all([
            fail('a', ['b']),
            const Pass(2),
            fail('c'),
          ]),
        ),
        ['a', 'b', 'c'],
      );
    });

    test('reads every item, also after a Fail', () {
      var read = 0;
      Checked<int> count(Checked<int> c) {
        read++;
        return c;
      }

      Checked.all([fail('a'), const Pass(1), fail('b')].map(count));
      expect(read, 3);
    });

    test('gives an empty list when there are no items', () {
      expect(Checked.all(<Checked<int>>[]).valueOrNull, isEmpty);
    });
  });

  group('every', () {
    test('is ok when all checks pass, and ignores their values', () {
      expect(Checked.every([const Pass(1), const Pass('x'), Checked.ok]), same(Checked.ok));
    });

    test('collects every issue', () {
      expect(codes(Checked.every([fail('a'), Checked.ok, fail('b')])), ['a', 'b']);
    });

    test('is ok when there are no checks', () {
      expect(Checked.every(const []).isPass, isTrue);
    });
  });
}
