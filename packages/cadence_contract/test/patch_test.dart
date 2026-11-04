import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// A change to a product, as a merge patch.
final class PatchTest {
  const PatchTest(this.name, this.note);

  /// The rule of the patch. The name must keep a value; the note can be cleared.
  static const rule = ObjectRule<PatchTest>(_read);

  final Patch<String> name;
  final Patch<String> note;

  Map<String, Object?> toData() => {...name.entry('name'), ...note.entry('note')};

  @override
  String toString() => 'PatchTest($name, $note)';
}

Checked<PatchTest> _read(ObjectReader f) {
  final name = f.patch('name', const TextRule(minLength: 1, maxLength: 20));
  final note = f.patch('note', const TextRule(maxLength: 50), clearable: true);
  return f.build(() => PatchTest(name.value, note.value));
}

/// The codes and pointers of the issues of [result].
List<String> issuesOf(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull ?? const <Issue>[]) '${issue.code} ${issue.at.pointer}',
];

void main() {
  group('Patch', () {
    test('valueOr keeps, clears or sets the current value', () {
      expect(const Patch<String>.absent().valueOr('old'), 'old');
      expect(const Patch<String>.cleared().valueOr('old'), isNull);
      expect(const Patch.set('new').valueOr('old'), 'new');
    });

    test('fold calls the function of the change', () {
      String describe(Patch<int> patch) =>
          patch.fold(absent: () => 'keep', cleared: () => 'clear', set: (value) => 'set $value');
      expect([const Patch<int>.absent(), const Patch<int>.cleared(), const Patch.set(3)].map(describe), [
        'keep',
        'clear',
        'set 3',
      ]);
    });

    test('entry gives no key, a null or the Data of the value', () {
      expect(const Patch<int>.absent().entry('n'), isEmpty);
      expect(const Patch<int>.cleared().entry('n'), {'n': null});
      expect(const Patch.set(3).entry('n', toData: (value) => '$value'), {'n': '3'});
    });

    test('two changes are equal if they have the same kind and value', () {
      expect(const Patch.set(1), const Patch.set(1));
      expect(const Patch.set(1), isNot(const Patch.set(2)));
      expect(const Patch<int>.absent(), const Patch<String>.absent());
      expect(const Patch<int>.absent().isAbsent, isTrue);
      expect(const Patch<int>.cleared().isAbsent, isFalse);
      expect('${const Patch.set(1)}', 'Patch.set(1)');
    });
  });

  group('ObjectReader.patch', () {
    test('a missing key is absent, null is cleared, and a value is set', () {
      final patch = PatchTest.rule.parse({'note': null}).valueOrNull!;
      expect((patch.name, patch.note), (const Patch<String>.absent(), const Patch<String>.cleared()));
      final set = PatchTest.rule.parse({'name': 'Mug', 'note': 'Blue'}).valueOrNull!;
      expect((set.name, set.note), (const Patch.set('Mug'), const Patch.set('Blue')));
    });

    test('null for a field that cannot be cleared is NullNotAllowed', () {
      expect(issuesOf(PatchTest.rule.parse({'name': null})), ['cadence.null_not_allowed /name']);
    });

    test('a value that the rule refuses gives its issue at the key, with the issues of each field', () {
      expect(issuesOf(PatchTest.rule.parse({'name': '', 'note': 7})), [
        'cadence.too_small /name',
        'cadence.type_mismatch /note',
      ]);
    });

    test('an empty patch changes nothing, and its Data is the same after a round', () {
      final empty = PatchTest.rule.parse(const <String, Object?>{}).valueOrNull!;
      expect(empty.toData(), isEmpty);
      final cleared = PatchTest.rule.parse({'note': null}).valueOrNull!;
      expect(cleared.toData(), {'note': null});
    });

    test('the description makes each field optional, and only a field that can be cleared nullable', () {
      final children = PatchTest.rule.describe().children;
      expect(PatchTest.rule.describe().constraints['required'], isNull);
      expect(children['name']?.constraints['nullable'], isNull);
      expect(children['note']?.constraints['nullable'], isTrue);
    });
  });
}
