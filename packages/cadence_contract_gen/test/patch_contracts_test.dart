import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:test/test.dart';

import 'fixtures/incoming_product_patch.dart';
import 'support/resolve.dart';

Checked<IncomingProductPatch> _read(ObjectReader f) {
  final name = f.patch(
    'name',
    const Described(TextRule(minLength: 1, maxLength: 50), 'The new name. A product must have a name.'),
  );
  final note = f.patch(
    'note',
    const Described(TextRule(maxLength: 200), 'The new note. `null` clears it.'),
    clearable: true,
  );
  final amount = f.patch('amount', const Described(Integer(min: 0), 'The new amount in minor units.'), clearable: true);
  final currency = f.patch(
    'currency_code',
    const Described(TextRule(pattern: r'^[A-Z]{3}$', patternName: 'currency'), 'The new currency.'),
    clearable: true,
  );
  final remindAt = f.patch(
    'remindAt',
    const Described(Timestamp(), 'The new time of the reminder. `null` clears it.'),
    clearable: true,
  );
  f.together(const ['amount', 'currency_code']);
  return f.build(
    () => IncomingProductPatch(
      name: name.value,
      note: note.value,
      amount: amount.value,
      currency: currency.value,
      remindAt: remindAt.value,
    ),
  );
}

Object? _data(IncomingProductPatch value) => IncomingProductPatch.contract.dataOf(value);

/// The code and the pointer of each issue of [result].
List<String> issuesOf(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull ?? const <Issue>[]) '${issue.code} ${issue.at.pointer}',
];

void main() {
  test('the part file is the same as the output of the generator', () async {
    final generated = generateContracts(
      await resolveLibrary('test/fixtures/incoming_product_patch.dart'),
      partOf: 'incoming_product_patch.dart',
    );
    expect(generated.errors, isEmpty);
    expect(
      generated.source,
      File('test/fixtures/incoming_product_patch.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      reason: 'Run `dart run build_runner build` in cadence_contract_gen.',
    );
  });

  test('the generated contract gives the same snapshot as its hand-written twin', () {
    // The hand-written twin of the contract. It must give the same snapshot.
    const twin = Contract<IncomingProductPatch>(name: 'IncomingProductPatch', schema: ObjectRule(_read), toData: _data);
    expect(IncomingProductPatch.contract.describe().toData(), twin.describe().toData());
  });

  test('a missing key is absent, null clears a field, and a value sets it', () {
    final patch = IncomingProductPatch.contract.parse({
      'note': null,
      'amount': 250,
      'currency_code': 'EUR',
      'remindAt': '2026-12-10T09:00:00Z',
    }).valueOrNull!;
    expect(patch.name, const Patch<String>.absent());
    expect(patch.note, const Patch<String?>.cleared());
    expect((patch.amount, patch.currency), (const Patch<int?>.set(250), const Patch<String?>.set('EUR')));
    expect(patch.remindAt, Patch<DateTime?>.set(DateTime.utc(2026, 12, 10, 9)));
  });

  test('the Data of a patch has only the keys that it changes, and parses again to the same patch', () {
    final patch = IncomingProductPatch(
      note: const Patch.cleared(),
      remindAt: Patch.set(DateTime.utc(2026, 12, 10, 9)),
    );
    final data = IncomingProductPatch.contract.encode(patch).valueOrNull;
    expect(data, {'note': null, 'remindAt': DataTimestamp(DateTime.utc(2026, 12, 10, 9))});
    expect(IncomingProductPatch.contract.parse(data).valueOrNull, patch);
  });

  test('null for a field that cannot be cleared, and a partial group, give their issues', () {
    expect(issuesOf(IncomingProductPatch.contract.parse({'name': null, 'amount': 5})), [
      'cadence.null_not_allowed /name',
      'cadence.inconsistent /currency_code',
    ]);
  });

  test('the generator reports a Patch outside an incoming body, a nullable Patch and an unknown group field', () async {
    final generated = generateContracts(
      await resolveLibrary('test/invalid/outgoing_patched.dart'),
      partOf: 'outgoing_patched.dart',
    );
    expect(generated.source, isNull);
    expect(generated.errors, [
      'OutgoingPatched: the `Patch` field `name` needs an `@IncomingBody` class or a variant of an incoming union.',
      'IncomingBadPatch: the `Patch` field `amount` must not be nullable, and must not have `@Default` or `@Present()`.',
      'IncomingBadPatch: `@Together` needs two or more fields of the class. These names are not fields: price.',
    ]);
  });
}
