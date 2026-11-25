import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  group('pointer', () {
    test('a source root gives the name of the source', () {
      expect(IssuePath.body.pointer, '/body');
      expect(IssuePath.query.pointer, '/query');
      expect(IssuePath.header.pointer, '/header');
      expect(IssuePath.path.pointer, '/path');
      expect(IssuePath.cookie.pointer, '/cookie');
    });

    test('field keys and item indexes follow the source', () {
      expect((IssuePath.body / 'sku').pointer, '/body/sku');
      expect((IssuePath.path / 'productId').pointer, '/path/productId');
      expect((IssuePath.body / 'lines' / 0 / 'productId').pointer, '/body/lines/0/productId');
      expect((IssuePath.body / 'lines' / 0 / 'options' / 1 / 'name').pointer, '/body/lines/0/options/1/name');
    });

    test('a relative path has no source in its pointer', () {
      expect((IssuePath.root / 'postcode').pointer, '/postcode');
      expect(const IssuePath([FieldKey('a'), ItemIndex(2)]).pointer, '/a/2');
    });

    test('the empty path gives the empty pointer', () {
      expect(IssuePath.root.pointer, '');
      expect(IssuePath.root.isEmpty, isTrue);
      expect(IssuePath.body.isEmpty, isFalse);
    });

    test('a source that is not a part of the request is not in the pointer', () {
      expect(const IssuePath.from(.store).pointer, '');
      expect((const IssuePath.from(.auth) / 'role').pointer, '/role');
    });
  });

  group('RFC 6901 escapes', () {
    test('"~" becomes "~0" and "/" becomes "~1"', () {
      expect((IssuePath.body / 'a/b').pointer, '/body/a~1b');
      expect((IssuePath.body / 'm~n').pointer, '/body/m~0n');
    });

    test('"~1" in a name becomes "~01", not "/"', () {
      expect((IssuePath.body / '~1').pointer, '/body/~01');
      expect((IssuePath.body / '~/').pointer, '/body/~0~1');
    });

    test('an empty name and a name with spaces are kept', () {
      expect((IssuePath.body / '').pointer, '/body/');
      expect((IssuePath.header / 'x-api key').pointer, '/header/x-api key');
    });
  });

  group('/', () {
    test('adds a FieldKey for a String and an ItemIndex for an int', () {
      expect((IssuePath.body / 'lines' / 3).segments, [const FieldKey('lines'), const ItemIndex(3)]);
    });

    test('adds a PathSegment as it is', () {
      expect((IssuePath.body / const ItemIndex(1)).segments, [const ItemIndex(1)]);
    });

    test('adds a FieldKey with the text of another value and does not throw', () {
      expect((IssuePath.body / 1.5).segments, [const FieldKey('1.5')]);
      expect((IssuePath.body / true).segments, [const FieldKey('true')]);
    });

    test('keeps the source and does not change the original path', () {
      final base = IssuePath.body / 'lines';
      final next = base / 0;
      expect(next.source, IssueSource.body);
      expect(base.pointer, '/body/lines');
      expect(next.pointer, '/body/lines/0');
    });

    test('gives a path that cannot be changed', () {
      final path = IssuePath.body / 'a';
      expect(() => path.segments.add(const FieldKey('b')), throwsUnsupportedError);
    });
  });

  group('equality', () {
    test('paths with the same source and segments are equal', () {
      expect(IssuePath.body / 'a' / 0, IssuePath.body / 'a' / 0);
      expect((IssuePath.body / 'a').hashCode, (IssuePath.body / 'a').hashCode);
      expect(IssuePath.root / 'a', const IssuePath([FieldKey('a')]));
    });

    test('a different source or segment makes a different path', () {
      expect(IssuePath.body / 'a', isNot(IssuePath.query / 'a'));
      expect(IssuePath.body / 'a', isNot(IssuePath.root / 'a'));
      expect(IssuePath.body / '0', isNot(IssuePath.body / 0));
    });
  });

  group('prefixed and withSource', () {
    test('prefixed adds each segment at the start, and keeps the source', () {
      final path = (IssuePath.body / 'sku').prefixed(const ItemIndex(2)).prefixed(const FieldKey('lines'));
      expect(path.segments, [const FieldKey('lines'), const ItemIndex(2), const FieldKey('sku')]);
      expect(path.pointer, '/body/lines/2/sku');
      expect(path, IssuePath.body / 'lines' / 2 / 'sku');
      expect(path.hashCode, (IssuePath.body / 'lines' / 2 / 'sku').hashCode);
      expect(path.isEmpty, isFalse);
    });

    test('a prefixed path gives segments that cannot be changed, and appends after the prefix', () {
      final path = IssuePath.root.prefixed(const FieldKey('a'));
      expect(() => path.segments.add(const FieldKey('b')), throwsUnsupportedError);
      expect((path / 'b').pointer, '/a/b');
    });

    test('withSource keeps the segments, and null makes the path relative', () {
      final path = IssuePath.root.prefixed(const FieldKey('a')) / 0;
      expect(path.withSource(.query), IssuePath.query / 'a' / 0);
      expect(path.withSource(.query).withSource(null), path);
    });
  });

  test('only the first five sources are a part of the request', () {
    expect(IssueSource.values.where((s) => s.inRequest), [
      IssueSource.path,
      IssueSource.query,
      IssueSource.header,
      IssueSource.cookie,
      IssueSource.body,
    ]);
  });
}
