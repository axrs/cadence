import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  final kinds = <IssueKind, (String, Map<String, Object?>)>{
    const Required(): ('cadence.required', {}),
    const UnknownField('nmae'): ('cadence.unknown_field', {'name': 'nmae'}),
    const TypeMismatch(expected: DataType.integer, received: DataType.nullValue): (
      'cadence.type_mismatch',
      {'expected': 'integer', 'received': 'null'},
    ),
    const NullNotAllowed(): ('cadence.null_not_allowed', {}),
    const TooSmall(Bound(measure: Measure.length, limit: 1)): (
      'cadence.too_small',
      {'measure': 'length', 'limit': 1, 'inclusive': true},
    ),
    const TooLarge(Bound(measure: Measure.scale, limit: 2)): (
      'cadence.too_large',
      {'measure': 'scale', 'limit': 2, 'inclusive': true},
    ),
    const NotMultipleOf(0.5): ('cadence.not_multiple_of', {'step': 0.5}),
    const InvalidFormat(Format.email): ('cadence.invalid_format', {'format': 'email'}),
    const InvalidFormat(Format.pattern('product id')): (
      'cadence.invalid_format',
      {'format': 'pattern', 'name': 'product id'},
    ),
    const NotOneOf(['card', 'invoice']): (
      'cadence.not_one_of',
      {
        'allowed': ['card', 'invoice'],
      },
    ),
    const NoVariantMatched(): ('cadence.no_variant_matched', {}),
    const NoVariantMatched('type'): ('cadence.no_variant_matched', {'discriminator': 'type'}),
    const DuplicateItem(0): ('cadence.duplicate_item', {'index': 0}),
    const DuplicateItem(0, by: 'name'): ('cadence.duplicate_item', {'index': 0, 'by': 'name'}),
    const Inconsistent(['startsAt', 'endsAt'], 'endsAfterStart'): (
      'cadence.inconsistent',
      {
        'fields': ['startsAt', 'endsAt'],
        'rule': 'endsAfterStart',
      },
    ),
    const FileTypeNotAllowed('application/pdf', ['image/png']): (
      'cadence.file_type_not_allowed',
      {
        'received': 'application/pdf',
        'allowed': ['image/png'],
      },
    ),
    const FileTypeMismatch(declared: 'image/png', sniffed: 'application/pdf'): (
      'cadence.file_type_mismatch',
      {'declared': 'image/png', 'sniffed': 'application/pdf'},
    ),
    const InvalidImage(): ('cadence.invalid_image', {}),
  };

  group('every input kind', () {
    for (final MapEntry(key: kind, value: (code, params)) in kinds.entries) {
      test('$code ${kind.params}', () {
        expect(kind.code, code);
        expect(kind.params, params);
        expect(kind.status, kind is TooDeep || kind is TooManyIssues ? 400 : 422);
        expect(kind.defaultSource, IssueSource.body);
        expect(kind.visibility, Visibility.public);
      });
    }

    test('gets its code and status from its static info', () {
      expect(const Required().descriptor, same(Required.info));
      expect(const TooSmall(Bound(measure: Measure.items, limit: 1)).descriptor, same(TooSmall.info));
      expect(InvalidFormat.info.code, 'cadence.invalid_format');
    });

    test('codes are unique', () {
      final infos = [
        Required.info,
        UnknownField.info,
        TypeMismatch.info,
        NullNotAllowed.info,
        TooSmall.info,
        TooLarge.info,
        NotMultipleOf.info,
        InvalidFormat.info,
        NotOneOf.info,
        NoVariantMatched.info,
        DuplicateItem.info,
        Inconsistent.info,
        FileTypeNotAllowed.info,
        FileTypeMismatch.info,
        InvalidImage.info,
        TooDeep.info,
        TooManyIssues.info,
      ];
      expect(infos.map((i) => i.code).toSet(), hasLength(infos.length));
    });
  });

  test('an issue of an input kind gets a pointer under the body', () {
    final issue = Issue(const Required(), at: IssuePath.root / 'name');
    expect(issue.source, IssueSource.body);
    expect(issue.pointer, '/body/name');
  });

  test('an exclusive bound says so in its params', () {
    const bound = Bound(measure: Measure.value, limit: 0, inclusive: false);
    expect(const TooSmall(bound).params, {'measure': 'value', 'limit': 0, 'inclusive': false});
  });

  test('a format of the app is not the built-in format with the same name', () {
    expect(const Format.pattern('email'), isNot(Format.email));
    expect(const Format.pattern('sku'), const Format.pattern('sku'));
    expect(Format.uuid.isPattern, isFalse);
  });

  test('the wire name of every data type is its name, except null', () {
    expect(DataType.values.map((t) => t.wireName), [
      'string',
      'integer',
      'number',
      'boolean',
      'object',
      'array',
      'bytes',
      'null',
    ]);
  });
}
