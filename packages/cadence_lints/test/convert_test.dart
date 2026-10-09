import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:cadence_lints/cadence_lints.dart';
import 'package:dart_style/dart_style.dart';
import 'package:test/test.dart';

import 'support/expected_lints.dart';

const _shop = '../../examples/shop/shop_contracts/lib/products/get_product.dart';
const _converted = 'test/fixtures/converted/get_product.dart';
const _generated = 'test/fixtures/converted/get_product.g.dart';

/// If this variable is `1`, the tests write the converted files again.
final _update = Platform.environment['UPDATE_GOLDENS'] == '1';

final _formatter = DartFormatter(
  languageVersion: DartFormatter.latestLanguageVersion,
  pageWidth: 120,
  trailingCommas: TrailingCommas.preserve,
);

String _read(String path) => File(path).readAsStringSync().replaceAll('\r\n', '\n');

/// Gives the `RequestContract` that `prefer_generated_contracts` finds in [unit].
InstanceCreationExpression _requestContract(ResolvedUnitResult unit) => PreferGeneratedContracts.find(unit.unit)
    .map((name) => name.parent! as InstanceCreationExpression)
    .singleWhere((creation) => creation.constructorName.type.name.lexeme == 'RequestContract');

void main() {
  test('the quick fix converts GetProduct into an annotated class', () async {
    final shop = await resolveFile(_shop);
    final changes = convertRequestContract(_requestContract(shop), content: shop.content, fileName: 'get_product.dart');
    expect(changes, isNotNull);
    // The fixture is in another folder, so it imports the files of the shop by their package.
    final converted = _formatter.format(
      SourceChange.applyAll(shop.content, changes!)
          .replaceAll('\r\n', '\n')
          .replaceFirst(
            "import '../rules/product_rules.dart';\nimport 'outgoing_product.dart';",
            "import 'package:shop_contracts/products/outgoing_product.dart';\n"
                "import 'package:shop_contracts/rules/product_rules.dart';",
          ),
    );
    if (_update) File(_converted).writeAsStringSync(converted);
    expect(converted, _read(_converted), reason: 'Run the tests with UPDATE_GOLDENS=1.');
  });

  test('the generator accepts the converted class', () async {
    final library = (await resolveFile(_converted)).libraryElement;
    final generated = generateContracts(library, partOf: 'get_product.dart');
    expect(generated.errors, isEmpty);
    if (_update) File(_generated).writeAsStringSync(generated.source!);
    expect(generated.source, _read(_generated), reason: 'Run the tests with UPDATE_GOLDENS=1.');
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
    ).map((name) => name.parent! as InstanceCreationExpression);
    expect(contracts, isNotEmpty);
    for (final contract in contracts) {
      expect(convertRequestContract(contract, content: unit.content, fileName: 'create_product.dart'), isNull);
    }
  });
}
