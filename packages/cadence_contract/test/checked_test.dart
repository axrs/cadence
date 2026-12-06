import 'package:cadence_contract/cadence_contract.dart';
import 'package:glados/glados.dart' show BoolAny, Glados, Glados2, IntAnys, any;
import 'package:test/test.dart';

import 'support/test_issue.dart';

/// A text form of a result, so that tests can compare two results.
String show<T>(Checked<T> checked) =>
    checked.fold(pass: (value) => 'pass $value', fail: (issues) => 'fail ${issues.map((i) => i.code).join(',')}');

Checked<int> fail(String code) => Fail(Issues.of(issue(code)));

void main() {
  group('Pass', () {
    const checked = Pass(2);

    test('gives its value', () {
      expect(checked.value, 2);
      expect(checked.valueOrNull, 2);
      expect(checked.valueOr(0), 2);
      expect(checked.issuesOrNull, isNull);
      expect(checked.isPass, isTrue);
      expect(checked.isFail, isFalse);
    });

    test('fold calls pass', () {
      expect(checked.fold(pass: (v) => 'pass $v', fail: (_) => 'fail'), 'pass 2');
    });

    test('map changes the value', () {
      expect(show(checked.map((v) => v * 10)), 'pass 20');
    });

    test('andThen starts the next operation', () {
      expect(show(checked.andThen((v) => Pass('$v!'))), 'pass 2!');
      expect(show(checked.andThen((_) => fail('next'))), 'fail next');
    });

    test('a value of null is a correct value', () {
      const nothing = Pass<int?>(null);
      expect(nothing.isPass, isTrue);
      expect(nothing.valueOr(5), isNull);
    });
  });

  group('Fail', () {
    final checked = fail('cadence.required');

    test('gives its issues', () {
      expect(checked.valueOrNull, isNull);
      expect(checked.valueOr(7), 7);
      expect(checked.issuesOrNull!.single.code, 'cadence.required');
      expect(checked.isPass, isFalse);
      expect(checked.isFail, isTrue);
    });

    test('fold calls fail', () {
      expect(checked.fold(pass: (_) => 'pass', fail: (i) => 'fail ${i.length}'), 'fail 1');
    });

    test('map keeps the issues and does not call the function', () {
      var calls = 0;
      final mapped = checked.map((v) => v + calls++);
      expect((show(mapped), calls), ('fail cadence.required', 0));
    });

    test('andThen keeps the issues and does not call the function', () {
      var calls = 0;
      final next = checked.andThen((v) => Pass(v + calls++));
      expect((show(next), calls), ('fail cadence.required', 0));
    });
  });

  test('Checked.ok is a Pass without a value', () {
    expect(Checked.ok, isA<Pass<void>>());
    expect(Checked.ok.isPass, isTrue);
  });

  test('a switch on Checked is exhaustive', () {
    String describe(Checked<int> c) => switch (c) {
      Pass(:final value) => 'value $value',
      Fail(:final issues) => 'issues ${issues.length}',
    };
    expect(describe(const Pass(1)), 'value 1');
    expect(describe(fail('x')), 'issues 1');
  });

  group('Issues', () {
    test('has the first issue and the other issues, in order', () {
      final issues = Issues.of(issue('a'), rest: [issue('b'), issue('c')]);
      expect(issues.map((i) => i.code), ['a', 'b', 'c']);
    });
  });

  group('the laws of andThen', () {
    Checked<int> half(int v) => v.isEven ? Pass(v ~/ 2) : fail('odd');
    Checked<int> minusOne(int v) => v > 0 ? Pass(v - 1) : fail('zero');
    Checked<int> checked(int value, {required bool passes}) => passes ? Pass(value) : fail('start');

    Glados(any.int).test('left identity: Pass(a).andThen(f) is f(a)', (a) {
      expect(show(Pass(a).andThen(half)), show(half(a)));
    });

    Glados2(any.int, any.bool).test('right identity: m.andThen(Pass.new) is m', (value, passes) {
      final m = checked(value, passes: passes);
      expect(show(m.andThen(Pass.new)), show(m));
    });

    Glados2(any.int, any.bool).test('associativity: m.andThen(f).andThen(g) is m.andThen((x) => f(x).andThen(g))', (
      value,
      passes,
    ) {
      final m = checked(value, passes: passes);
      expect(show(m.andThen(half).andThen(minusOne)), show(m.andThen((x) => half(x).andThen(minusOne))));
    });

    Glados2(any.int, any.bool).test('map is andThen with Pass', (value, passes) {
      final m = checked(value, passes: passes);
      expect(show(m.map((v) => v + 1)), show(m.andThen((v) => Pass(v + 1))));
    });
  });
}
