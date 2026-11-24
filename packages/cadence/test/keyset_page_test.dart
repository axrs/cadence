import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

enum ItemSort { createdAt, price }

const byNewest = [SortKey(ItemSort.createdAt, descending: true)];
const byPrice = [SortKey(ItemSort.price), SortKey(ItemSort.createdAt, descending: true)];
const columns = {ItemSort.createdAt: 'created_at', ItemSort.price: 'price'};

PageRequest<ItemSort> request(List<SortKey<ItemSort>> sort, {Cursor? cursor, int limit = 2}) =>
    PageRequest(limit: limit, sort: sort, cursor: cursor);

Cursor cursor(PageDirection direction, List<Object?> keys) => Cursor(direction: direction, keys: keys, text: 'c');

Checked<List<KeysetColumn<String>>> columnsOf(PageRequest<ItemSort> request) =>
    keysetColumnsOf(request, keyset: 'TestKeyset', columns: columns, tieBreaker: 'id');

Page<int> pageOf(PageRequest<ItemSort> request, List<int> rows) =>
    keysetPageOf(request, rows, keysOf: (item) => [item]);

/// The items, the next keys and the prev keys of the [page].
List<Object?> shapeOf(Page<int> page) => [page.items, page.next, page.prev];

void main() {
  group('keysetColumnsOf', () {
    test('gives the columns of the sort and the tie-breaker in the direction of the last key', () {
      expect(columnsOf(request(byPrice)).valueOrNull, [
        (column: 'price', descending: false),
        (column: 'created_at', descending: true),
        (column: 'id', descending: true),
      ]);
    });

    test('gives the tie-breaker in ascending order for no sort', () {
      expect(columnsOf(request(const [])).valueOrNull, [(column: 'id', descending: false)]);
    });

    test('fails with Unexpected for offset paging', () {
      final result = columnsOf(const PageRequest(limit: 2, sort: byNewest, offset: 0));

      expect(result, isFail(hasIssue(code: 'cadence.unexpected')));
    });

    test('fails with Unexpected for a key of the sort with no column', () {
      final result = keysetColumnsOf(
        request(byPrice),
        keyset: 'TestKeyset',
        columns: const <ItemSort, String>{},
        tieBreaker: 'id',
      );

      expect(result, isFail(hasIssue(code: 'cadence.unexpected')));
    });

    test('fails with InvalidCursor at the query for a cursor with the wrong number of keys', () {
      final result = columnsOf(request(byNewest, cursor: cursor(.forward, [1])));

      expect(result, isFail(hasIssue(code: 'cadence.invalid_cursor', pointer: '/query/cursor')));
    });

    test('accepts a cursor with one key for each column', () {
      expect(columnsOf(request(byNewest, cursor: cursor(.forward, [1, 'a']))), isA<Pass<Object?>>());
    });
  });

  group('keysetPageOf', () {
    test('a first page with an extra row has a next key and no prev key', () {
      final page = pageOf(request(byNewest), [1, 2, 3]);

      expect(shapeOf(page), [
        [1, 2],
        [2],
        null,
      ]);
    });

    test('a last forward page has a prev key and no next key', () {
      final page = pageOf(request(byNewest, cursor: cursor(.forward, [2])), [3]);

      expect(shapeOf(page), [
        [3],
        null,
        [3],
      ]);
    });

    test('a backward page reverses the rows and has a next key', () {
      final page = pageOf(request(byNewest, cursor: cursor(.backward, [5])), [4, 3]);

      expect(shapeOf(page), [
        [3, 4],
        [4],
        null,
      ]);
    });

    test('a backward page with an extra row has a prev key', () {
      final page = pageOf(request(byNewest, cursor: cursor(.backward, [5])), [4, 3, 2]);

      expect(shapeOf(page), [
        [3, 4],
        [4],
        [3],
      ]);
    });

    test('an empty page has no keys', () {
      final page = pageOf(request(byNewest, cursor: cursor(.forward, [9])), const []);

      expect(shapeOf(page), [isEmpty, null, null]);
    });
  });

  group('cursorKeyOf', () {
    test('gives a DateTime as an ISO 8601 text in UTC', () {
      final at = DateTime.utc(2026, 12, 13, 9).toLocal();

      expect(cursorKeyOf(at), '2026-12-13T09:00:00.000Z');
    });

    test('gives another value with no change', () {
      expect([cursorKeyOf('a'), cursorKeyOf(1), cursorKeyOf(true), cursorKeyOf(null)], ['a', 1, true, null]);
    });
  });
}
