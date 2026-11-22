import 'dart:io';

import 'package:cadence/cadence.dart' show jsonSchemaDialect;
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/contracts_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';
import 'support/shop_snapshot.dart';

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments) => runCli(
    arguments,
    directory: dir,
    out: out,
    err: err,
    runner: FakeAppRunner(
      Pass({
        'issues': const <Object?>[],
        'mediaTypes': const ['application/json'],
        'versions': {'1': shopSnapshot()},
      }),
    ),
  );

  test('contractUses finds each request, body and event with a name, and the places that use it', () {
    final uses = contractUses({'1': shopSnapshot()});
    expect(
      uses.keys,
      containsAll(['IncomingGetProduct', 'OutgoingProduct', 'OutgoingProductList', 'ProductCreated']),
    );
    expect(uses['IncomingGetProduct']!.uses, ['v1 GetProduct request']);
    expect(uses['OutgoingProduct']!.uses, containsAll(['v1 GetProduct 200', 'v1 CreateProduct 201']));
    expect(uses['ProductCreated']!.uses, ['v1 event']);
    expect(uses.keys.toList(), [...uses.keys]..sort());
  });

  test('without a name, lists each contract and the places that use it', () async {
    expect(await cli(const ['contracts']), exitOk);
    final lines = out.toString().trim().split('\n');
    expect(lines, contains(matches(RegExp(r'^IncomingGetProduct +v1 GetProduct request$'))));
    expect(lines.where((line) => line.startsWith('OutgoingProduct ')).single, contains('v1 GetProduct 200'));
  });

  test('with a name, writes the uses, the JSON Schema and the CDDL of the contract', () async {
    expect(await cli(const ['contracts', 'OutgoingProduct']), exitOk);
    final text = out.toString();
    expect(text, startsWith('OutgoingProduct (object)\n\nUsed by:\n  - v1 '));
    expect(text, contains('JSON Schema:\n{\n  "\$schema": "$jsonSchemaDialect",\n  "title": "OutgoingProduct"'));
    expect(text, contains('CDDL:\nOutgoingProduct = { '));
  });

  test('with a name that is not a contract, names the contracts, and gives 1', () async {
    expect(await cli(const ['contracts', 'Nothing']), exitProblem);
    expect(err.toString(), contains('The app has no contract Nothing. The contracts are: IncomingCreateProduct, '));
  });

  test('two names are a wrong use, and give 64', () async {
    expect(await cli(const ['contracts', 'A', 'B']), exitUsage);
  });
}
