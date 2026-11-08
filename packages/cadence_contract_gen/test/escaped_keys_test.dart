import 'dart:io';

import 'package:cadence_contract_gen/builder.dart';
import 'package:test/test.dart';

import 'fixtures/escaped_keys.dart';
import 'support/resolve.dart';

void main() {
  test('the part file is the same as the output of the generator', () async {
    final generated = generateContracts(
      await resolveLibrary('test/fixtures/escaped_keys.dart'),
      partOf: 'escaped_keys.dart',
    );
    expect(generated.errors, isEmpty);
    expect(
      generated.source,
      File('test/fixtures/escaped_keys.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      reason: 'Run `dart run build_runner build` in cadence_contract_gen.',
    );
  });

  test(r'a key with $, a quote or a backslash, and a wire name with a quote, read and write the same text', () {
    final data = {r'$ref': '#/a', r'$schema': 'draft', r"it's\here": 'q', 'mark': "it's"};
    final link = IncomingLink.contract.parse(data).valueOrNull!;
    expect((link.ref, link.schema, link.quote, link.mark), ('#/a', 'draft', 'q', Mark.quoted));
    final out = OutgoingLink.contract.toData(const OutgoingLink(ref: '#/b', mark: Mark.dollar));
    expect(out, {r'$ref': '#/b', 'mark': r'$dollar'});
  });
}
