import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:cadence_lints/cadence_lints.dart';
import 'package:dart_style/dart_style.dart';
import 'package:test/test.dart';

import 'support/expected_lints.dart';

/// The hand-written GetProduct, as the shop had it before the generated contracts.
const _shop = 'test/fixtures/hand_written/get_product.dart';
const _converted = 'test/fixtures/converted/get_product.dart';
const _generated = 'test/fixtures/converted/get_product.g.dart';

/// If this variable is `1`, the tests write the converted files again.
final _update = Platform.environment['UPDATE_GOLDENS'] == '1';

final _formatter = DartFormatter(
  languageVersion: DartFormatter.latestLanguageVersion,
  pageWidth: 120,
  trailingCommas: .preserve,
);

String _read(String path) => File(path).readAsStringSync().replaceAll('\r\n', '\n');

/// Gives the `RequestContract` that `prefer_generated_contracts` finds in [unit].
InstanceCreationExpression _requestContract(ResolvedUnitResult unit) => PreferGeneratedContracts.find(unit.unit)
    .map((name) => name.parent)
    .whereType<InstanceCreationExpression>()
    .singleWhere((creation) => creation.constructorName.type.name.lexeme == 'RequestContract');

/// Expects that the golden file at [path] has the [text]. With `UPDATE_GOLDENS=1`, writes the [text] first.
void _expectGolden(String path, String text) {
  if (_update) File(path).writeAsStringSync(text);
  expect(text, _read(path), reason: 'Run the tests with UPDATE_GOLDENS=1.');
}

void main() {
  test('the quick fix converts GetProduct into an annotated class', () async {
    final shop = await resolveFile(_shop);
    final changes = convertRequestContract(_requestContract(shop), content: shop.content, fileName: 'get_product.dart');
    expect(changes, isNotNull);
    final converted = _formatter.format(SourceChange.applyAll(changes!, shop.content).replaceAll('\r\n', '\n'));
    _expectGolden(_converted, converted);
  });

  test('an empty list default with no type becomes a typed set, not a map', () async {
    final shop = await resolveFile(_shop);
    final untyped = shop.content.replaceAll('const <ProductInclude>[]', 'const []');
    expect(untyped, isNot(shop.content));
    // The analysis of `task check` does not read a folder with a name that starts with a dot.
    final file = File('test/fixtures/.written/untyped_default.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(untyped);
    addTearDown(() => file.parent.deleteSync(recursive: true));
    final unit = await resolveFile(file.path);
    final changes = convertRequestContract(_requestContract(unit), content: unit.content, fileName: 'get_product.dart');
    final converted = SourceChange.applyAll(changes!, unit.content);
    expect(converted, contains('@Default(<ProductInclude>{})'));
  });

  test('the generator accepts the converted class', () async {
    final library = (await resolveFile(_converted)).libraryElement;
    final generated = generateContracts(library, partOf: 'get_product.dart');
    expect(generated.errors, isEmpty);
    _expectGolden(_generated, generated.source!);
  });

  test('the rule finds the hand-written contract, and not the converted contract', () async {
    expect(PreferGeneratedContracts.find((await resolveFile(_shop)).unit), hasLength(1));
    expect(PreferGeneratedContracts.find((await resolveFile(_converted)).unit), isEmpty);
    expect(PreferGeneratedContracts.find((await resolveFile(_generated)).unit), isEmpty);
  });

  test('the quick fix gives no change for a contract that it does not know', () async {
    final unit = await resolveFile('../../examples/shop/shop_contracts/lib/products/create_product.dart');
    final contracts = PreferGeneratedContracts.find(
      unit.unit,
    ).map((name) => name.parent).whereType<InstanceCreationExpression>();
    expect(contracts, isNotEmpty);
    final changes = contracts.map(
      (contract) => convertRequestContract(contract, content: unit.content, fileName: 'create_product.dart'),
    );
    expect(changes, everyElement(isNull));
  });
}
