import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The address of DynamoDB Local. If it is not set, the tests that need DynamoDB are skipped.
final dynamoUrl = Platform.environment['CADENCE_DYNAMODB_URL'];

const keys = AwsCredentials(accessKeyId: 'AKIDLOCAL', secretAccessKey: 'local');

enum NoteSort { position, name }

const sorts = {
  NoteSort.position: DynamoSort(keys: ['pk', 'sk']),
  NoteSort.name: DynamoSort(index: 'byName', keys: ['pk', 'sk', 'name']),
};

/// The names of the notes, in the order of their position. Their names sort in an other order.
const names = ['kiwi', 'apple', 'fig', 'date', 'lime', 'cherry', 'banana'];

PageRequest<NoteSort> request({int limit = 3, NoteSort? by, bool descending = false, Cursor? cursor}) => PageRequest(
  limit: limit,
  sort: [if (by != null) SortKey(by, descending: descending)],
  cursor: cursor,
);

/// The cursor that the engine gives back for [keys], after it went through JSON.
Cursor cursorOf(List<Object?> keys, PageDirection direction) =>
    Cursor(direction: direction, keys: jsonDecode(jsonEncode(keys)) as List<Object?>, text: 'signed');

void main() {
  group('DynamoPage.of', () {
    test('refuses offset paging, two sort keys, a sort with no index and a cursor of an other index', () {
      expect(
        DynamoPage.of(const PageRequest<NoteSort>(limit: 3, sort: [], offset: 3), sorts: sorts),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
      const two = PageRequest(limit: 3, sort: [SortKey(NoteSort.name), SortKey(NoteSort.position)]);
      expect(DynamoPage.of(two, sorts: sorts), isFail(hasIssue(code: 'cadence.too_large', pointer: '/query/sort')));
      expect(DynamoPage.of(request(), sorts: sorts), isFail(hasIssue(code: 'cadence.unexpected')));
      final wrong = cursorOf([
        {
          'pk': {'S': 'shop'},
        },
      ], PageDirection.forward);
      expect(
        DynamoPage.of(
          request(by: NoteSort.name, cursor: wrong),
          sorts: sorts,
        ),
        isFail(hasIssue(code: 'cadence.invalid_cursor', pointer: '/query/cursor')),
      );
    });

    test('covers gives every sort with no index, and a total', () {
      const paging = Paging<NoteSort>.cursor(
        sorts: NoteSort.values,
        defaultSort: 'position',
        tieBreaker: 'id',
        total: true,
      );
      final result = DynamoPage.covers(paging, sorts: {NoteSort.position: sorts[NoteSort.position]!});
      expect((result as Fail<void>).issues, hasLength(2));
      expect(DynamoPage.covers(paging.copyWithoutTotal, sorts: sorts), isPass());
    });
  });

  group('on DynamoDB Local', skip: dynamoUrl == null ? 'set CADENCE_DYNAMODB_URL to run' : null, () {
    late DynamoDbClient client;
    late String table;

    setUp(() async {
      client = DynamoDbClient(
        signer: const SigV4(keys, region: 'us-east-1', service: 'dynamodb'),
        endpoint: Uri.parse(dynamoUrl!),
      );
      table = 'cadence_notes_${Random().nextInt(1 << 30)}';
      expect(
        await client.call('CreateTable', {
          'TableName': table,
          'AttributeDefinitions': [
            {'AttributeName': 'pk', 'AttributeType': 'S'},
            {'AttributeName': 'sk', 'AttributeType': 'N'},
            {'AttributeName': 'name', 'AttributeType': 'S'},
          ],
          'KeySchema': [
            {'AttributeName': 'pk', 'KeyType': 'HASH'},
            {'AttributeName': 'sk', 'KeyType': 'RANGE'},
          ],
          'GlobalSecondaryIndexes': [
            {
              'IndexName': 'byName',
              'KeySchema': [
                {'AttributeName': 'pk', 'KeyType': 'HASH'},
                {'AttributeName': 'name', 'KeyType': 'RANGE'},
              ],
              'Projection': {'ProjectionType': 'ALL'},
            },
          ],
          'BillingMode': 'PAY_PER_REQUEST',
        }),
        isPass(),
      );
      for (final (position, name) in names.indexed) {
        await client.call('PutItem', {
          'TableName': table,
          'Item': {
            'pk': {'S': 'shop'},
            'sk': {'N': '$position'},
            'name': {'S': name},
          },
        });
      }
    });

    tearDown(() async {
      await client.call('DeleteTable', {'TableName': table});
      client.close();
    });

    /// Reads one page, as a store does.
    Future<Page<String>> read(PageRequest<NoteSort> page, {String? filter}) async {
      final paging = DynamoPage.of(page, sorts: sorts, defaultSort: sorts[NoteSort.position]).valueOrNull!;
      final output = (await client.call(
        'Query',
        paging.query({
          'TableName': table,
          'KeyConditionExpression': 'pk = :pk',
          'FilterExpression': ?filter,
          if (filter != null) 'ExpressionAttributeNames': {'#name': 'name'},
          'ExpressionAttributeValues': {
            ':pk': {'S': 'shop'},
            if (filter != null) ':letter': {'S': 'g'},
          },
        }),
      )).valueOrNull!;
      final items = (output['Items']! as List).cast<Map<String, Object?>>();
      return paging.page(output, [for (final item in items) (item['name']! as Map)['S']! as String]);
    }

    /// Reads every page forward from the start, then back to the start, and gives the names of each page.
    Future<(List<List<String>>, List<List<String>>)> walk({
      NoteSort? by,
      bool descending = false,
      String? filter,
    }) async {
      final forward = <List<String>>[];
      var page = await read(
        request(by: by, descending: descending),
        filter: filter,
      );
      forward.add(page.items);
      for (var next = page.next; next != null; next = page.next) {
        page = await read(
          request(by: by, descending: descending, cursor: cursorOf(next, PageDirection.forward)),
          filter: filter,
        );
        forward.add(page.items);
      }
      final backward = [page.items];
      for (var prev = page.prev; prev != null; prev = page.prev) {
        page = await read(
          request(by: by, descending: descending, cursor: cursorOf(prev, PageDirection.backward)),
          filter: filter,
        );
        backward.add(page.items);
      }
      return (forward, backward.reversed.toList());
    }

    test('the default sort pages the table forward and back', () async {
      final (forward, backward) = await walk();
      expect(forward, [
        ['kiwi', 'apple', 'fig'],
        ['date', 'lime', 'cherry'],
        ['banana'],
      ]);
      expect(backward, forward, reason: 'the pages back are the same pages');
    });

    test('a sort on an index pages in both directions', () async {
      final (forward, backward) = await walk(by: NoteSort.name);
      expect(forward.expand((page) => page), [...names]..sort());
      expect(backward, forward);
      final (down, up) = await walk(by: NoteSort.name, descending: true);
      expect(down.expand((page) => page), ([...names]..sort()).reversed);
      expect(up, down);
    });

    test('a filter can give a short page with a next page, and the pages hold every match', () async {
      final (forward, _) = await walk(filter: '#name > :letter');
      expect(forward.first, ['kiwi'], reason: 'the filter dropped three of the four items that the page read');
      expect(forward.length, greaterThan(1));
      expect(forward.expand((page) => page), [
        for (final name in names)
          if (name.compareTo('g') > 0) name,
      ]);
    });
  });
}

extension on Paging<NoteSort> {
  Paging<NoteSort> get copyWithoutTotal =>
      Paging.cursor(sorts: this.sorts, defaultSort: defaultSort, tieBreaker: tieBreaker);
}
