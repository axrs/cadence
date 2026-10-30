import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

enum Sort { name }

const item = Contract<String>(name: 'OutgoingTag', schema: TextRule(), toData: _toData);

Object? _toData(String value) => value;

const request = PageRequest<Sort>(limit: 2, sort: [SortKey(Sort.name)]);

void main() {
  final contract = OutgoingPage.of(item);

  test('the name is the name of the item with Page', () {
    expect(contract.name, 'OutgoingTagPage');
  });

  test('next and prev are always in the Data, and total only if it is not null', () {
    expect(contract.encode(const OutgoingPage(items: ['a', 'b'], limit: 2, next: 'n')).valueOrNull, {
      'items': ['a', 'b'],
      'page': {'limit': 2, 'next': 'n', 'prev': null},
    });
    expect(contract.encode(const OutgoingPage(items: [], limit: 2, total: 0)).valueOrNull, {
      'items': <Object?>[],
      'page': {'limit': 2, 'next': null, 'prev': null, 'total': 0},
    });
  });

  test('a page of an item contract with a wider static type makes its Data', () {
    // `ResponseSpec.page` gives the item as a `Contract<Object?>`.
    const Contract<Object?> wide = item;
    expect(OutgoingPage.of(wide).encode(const OutgoingPage(items: ['a'], limit: 1)).valueOrNull, {
      'items': ['a'],
      'page': {'limit': 1, 'next': null, 'prev': null},
    });
    expect(wide.dataOf('b'), 'b');
  });

  test('the Data parses again', () {
    final page = contract.parse({
      'items': ['a'],
      'page': {'limit': 2, 'next': null, 'prev': 'p', 'total': 9},
    }).valueOrNull!;
    expect(page.items, ['a']);
    expect((page.limit, page.next, page.prev, page.total), (2, null, 'p', 9));
  });

  test('an item that the item contract does not accept is a ContractViolation', () {
    final issues = OutgoingPage.of(
      const Contract<int>(name: 'OutgoingId', schema: Integer(min: 0), toData: _int),
    ).encode(const OutgoingPage(items: [-1], limit: 2)).issuesOrNull!;
    expect(issues.single.code, 'cadence.contract_violation');
    expect(issues.single.causes!.single.pointer, '/body/items/0');
  });

  test('Page.map changes the items and keeps the boundaries', () {
    const page = Page<int>(items: [1, 2], request: request, next: ['b', 2], total: 5);
    final mapped = page.map((value) => '$value');
    expect(
      [mapped.items, mapped.next],
      [
        ['1', '2'],
        ['b', 2],
      ],
    );
    expect((mapped.prev, mapped.total), (null, 5));
    expect('$mapped', 'Page(2 items, next: true, prev: false)');
  });

  test('ResponseSpec.page has the contract of the page and the link header', () {
    final spec = ResponseSpec.page(item);
    expect(spec.contract?.name, 'OutgoingTagPage');
    expect(spec.headers, {'link'});
  });
}

Object? _int(int value) => value;
