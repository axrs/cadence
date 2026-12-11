import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:test/test.dart';

import 'fixtures/typed_contracts.dart';
import 'support/resolve.dart';
import 'support/typed_twins.dart' as twin;

void main() {
  test('the part file is the same as the output of the generator', () async {
    final generated = generateContracts(
      await resolveLibrary('test/fixtures/typed_contracts.dart'),
      partOf: 'typed_contracts.dart',
    );
    expect(generated.errors, isEmpty);
    expect(
      generated.source,
      File('test/fixtures/typed_contracts.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      reason: 'Run `dart run build_runner build` in cadence_contract_gen.',
    );
  });

  test('each contract with rules from the Dart types gives the same snapshot as its hand-written twin', () {
    expect(OutgoingItem.contract.describe().toData(), twin.outgoingItem.describe().toData());
    expect(IncomingItem.contract.describe().toData(), twin.incomingItem.describe().toData());
    expect(IncomingListItems.contract.describe().toData(), twin.incomingListItems.describe().toData());
  });

  final item = OutgoingItem(
    name: 'Lamp',
    count: 2,
    ratio: null,
    live: true,
    updatedAt: DateTime.utc(2026, 12, 8),
    image: Uint8List.fromList([1, 2]),
    availability: .inStock,
    tags: const ['a'],
    includes: const {.stock},
    counts: const {'a': 1},
    times: [DateTime.utc(2026)],
    states: const {'nz': .sold},
  );

  test('the Data of each type is the same as the Data of the twin', () {
    final data = OutgoingItem.contract.encode(item).valueOrNull! as Map;
    expect(data, twin.outgoingItem.encode(item).valueOrNull);
    expect(data['availability'], 'in_stock');
    expect(data['includes'], ['stock']);
  });

  test('the Data of each type parses again', () {
    final parsed = OutgoingItem.contract.parse(OutgoingItem.contract.encode(item).valueOrNull).valueOrNull!;
    expect((parsed.availability, parsed.updatedAt), (Availability.inStock, DateTime.utc(2026, 12, 8)));
    expect(parsed.includes, {ItemInclude.stock});
    expect(parsed.image, [1, 2]);
  });

  test('an incoming set has its default, and a csv query reads each item', () {
    final body = IncomingItem.contract.parse({'code': 'abc'}).valueOrNull!;
    expect(body.include, isEmpty);
    expect(body.when, isNull);
    expect(IncomingItem.contract.parse({'code': 'abcdef'}).issuesOrNull!.single.kind, isA<TooLarge>());

    final request = IncomingListItems.contract
        .parse(
          const RequestParts(
            path: {'storeId': 's_1'},
            query: {
              'include': ['images,stock'],
            },
          ),
        )
        .valueOrNull!;
    expect((request.storeId, request.since), ('s_1', null));
    expect(request.include, {ItemInclude.images, ItemInclude.stock});
  });

  test('the members compare the items of a list, a set and a map, and the bytes', () {
    final parsed = OutgoingItem.contract.parse(OutgoingItem.contract.encode(item).valueOrNull).valueOrNull!;
    expect(parsed, item);
    expect(parsed.hashCode, item.hashCode);
    expect(item.copyWith(includes: {.images}), isNot(item));
    expect(item.copyWith(counts: {'a': 1}), item);
  });
}
