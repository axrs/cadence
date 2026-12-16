import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'fixtures/flat_contracts.dart';
import 'fixtures/nested_contracts.dart';
import 'fixtures/typed_contracts.dart';

/// Gives the parts that a server reads from the request that a client sends with [client].
///
/// The function makes the work of a codec and a router, with no HTTP: it puts each value in a list, makes the names
/// of the headers lower case, and reads the cookies from the header `cookie`.
RequestParts _received(ClientRequestParts client) {
  List<String> values(Object value) => value is List ? value.cast<String>() : [value as String];
  final headers = {for (final MapEntry(:key, :value) in client.headers.entries) key.toLowerCase(): value};
  final cookie = headers.remove('cookie');
  return RequestParts(
    path: client.path,
    query: {for (final MapEntry(:key, :value) in client.query.entries) key: values(value)},
    headers: {for (final MapEntry(:key, :value) in headers.entries) key: values(value)},
    cookies: {
      for (final part in cookie?.split('; ') ?? const <String>[])
        part.substring(0, part.indexOf('=')): part.substring(part.indexOf('=') + 1),
    },
    body: client.body == null ? null : DecodedBody(client.body),
  );
}

/// Sends [value] with the `toRequest` of [contract], and reads the request again.
T _roundTrip<T>(RequestContract<T> contract, T value) {
  final client = contract.toRequest;
  expect(client, isNotNull, reason: 'the generator writes toRequest');
  return contract.parse(_received(client!(value))).valueOrNull as T;
}

void main() {
  test('toRequest puts each field in its part, and the reader gives the same value', () {
    const full = IncomingUpdateNote(
      noteId: 'n_1',
      limit: 5,
      search: 'lamp',
      ifMatch: '"v2"',
      session: 'abc',
      body: {'title': 'Lamp'},
    );
    final client = IncomingUpdateNote.contract.toRequest!(full);
    expect(client.path, {'noteId': 'n_1'});
    expect(client.query, {'limit': '5', 'q': 'lamp'});
    expect(client.headers, {'if-match': '"v2"', 'cookie': 'session=abc'});
    expect(client.body, {'title': 'Lamp'});
    expect(_roundTrip(IncomingUpdateNote.contract, full), full);
  });

  test('a null value is absent from the request', () {
    const empty = IncomingUpdateNote(noteId: 'n_1', limit: 20, search: null, ifMatch: null, session: null, body: {});
    final client = IncomingUpdateNote.contract.toRequest!(empty);
    expect(client.query, {'limit': '20'});
    expect(client.headers, isEmpty);
    expect(_roundTrip(IncomingUpdateNote.contract, empty), empty);
  });

  test('a csv set, a timestamp and an empty set go to the query, and read again', () {
    final request = IncomingListItems(
      storeId: 's_1',
      include: const {.images, .stock},
      since: DateTime.utc(2026, 12, 8, 10),
    );
    final client = IncomingListItems.contract.toRequest!(request);
    expect(client.query, {'include': 'images,stock', 'since': '2026-12-08T10:00:00.000Z'});
    final read = _roundTrip(IncomingListItems.contract, request);
    expect((read.storeId, read.since), (request.storeId, request.since));
    expect(read.include, request.include);

    const none = IncomingListItems(storeId: 's_1', include: {}, since: null);
    expect(IncomingListItems.contract.toRequest!(none).query, isEmpty);
    expect(_roundTrip(IncomingListItems.contract, none).include, isEmpty);
  });

  test('a list in the path or a header is one text with commas, and reads again', () {
    const both = IncomingCompare(ids: ['a', 'b'], tags: ['x', 'y']);
    final client = IncomingCompare.contract.toRequest!(both);
    expect(client.path, {'ids': 'a,b'});
    expect(client.headers, {'x-tags': 'x,y'});
    final read = _roundTrip(IncomingCompare.contract, both);
    expect(read.ids, ['a', 'b']);
    expect(read.tags, ['x', 'y']);
  });

  test('a list in the path that the server cannot read back is absent, so the client refuses the request', () {
    final client = IncomingCompare.contract.toRequest!(const IncomingCompare(ids: ['a,b']));
    expect(client.path, isEmpty);
    expect(client.headers, isEmpty);
  });

  test('a nested body gives the Data of its contract', () {
    final order = IncomingCreateOrder.contract.parse({
      'shipping': {'line1': '1 Queen St'},
      'billing': null,
      'lines': [
        {'sku': 'LAMP', 'quantity': 2},
      ],
      'payment': {'type': 'invoice'},
      'shapes': null,
    }).valueOrNull!;
    final request = IncomingCreateOrderRequest(shopId: 'shp_1', body: order);
    final read = _roundTrip(IncomingCreateOrderRequest.contract, request);
    expect((read.shopId, read.body), ('shp_1', order));
  });
}
