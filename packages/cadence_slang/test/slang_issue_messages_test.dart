import 'package:cadence/cadence.dart' show Languages;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_slang/cadence_slang.dart';
import 'package:slang/generated.dart' show Node;
import 'package:slang/slang.dart';
import 'package:test/test.dart';

/// The entries of each locale, by their path in the flat map, as Slang generates them.
final _entries = <_Locale, Map<String, Object>>{
  _Locale.en: {
    'cadence.required': 'This is needed',
    'cadence.payloadTooLarge': ({required num n}) => n == 1 ? 'At most $n byte, please' : 'At most $n bytes, please',
    'cadence.methodNotAllowed': ({required Object method}) => 'No $method here',
    'cadence.notFound': ({required Object thing}) => 'No $thing',
    'cadence.title404': 'Nothing here',
    'cadence.shop.sku_taken': ({required Object sku}) => 'The SKU $sku is taken',
  },
  _Locale.de: {'cadence.required': 'Erforderlich'},
};

enum _Locale with BaseAppLocale<_Locale, _Translations> {
  en('en'),
  de('de');

  const _Locale(this.languageCode);

  @override
  final String languageCode;

  @override
  String? get scriptCode => null;

  @override
  String? get countryCode => null;

  @override
  Future<_Translations> build({
    Map<String, Node>? overrides,
    PluralResolver? cardinalResolver,
    PluralResolver? ordinalResolver,
  }) async => buildSync();

  @override
  _Translations buildSync({
    Map<String, Node>? overrides,
    PluralResolver? cardinalResolver,
    PluralResolver? ordinalResolver,
  }) => _Translations(this);
}

final class _Translations with BaseTranslations<_Locale, _Translations> {
  _Translations(_Locale locale)
    : $meta = TranslationMetadata(locale: locale, overrides: const {}, cardinalResolver: null, ordinalResolver: null) {
    $meta.setFlatMapFunction((path) => _entries[locale]![path]);
  }

  @override
  final TranslationMetadata<_Locale, _Translations> $meta;
}

final class _SkuTaken extends DomainIssue {
  const _SkuTaken(this.sku);

  final String sku;

  static const info = IssueInfo<_SkuTaken>('shop.sku_taken', status: 409);

  @override
  IssueInfo<_SkuTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => {'sku': sku};
}

/// A domain kind with eight params.
final class _Many extends DomainIssue {
  const _Many();

  static const info = IssueInfo<_Many>('shop.many', status: 409);

  @override
  IssueInfo<_Many> get descriptor => info;

  @override
  Map<String, Object?> get params => {for (final name in 'abcdefgh'.split('')) name: '${name.codeUnitAt(0) - 96}'};
}

void main() {
  late SlangIssueMessages english;
  setUpAll(() async => english = await SlangIssueMessages.of(_Locale.en));
  const cadence = EnglishIssueMessages();

  test('an entry with no arguments gives its text', () {
    expect(english.message(Issue(const Required())), 'This is needed');
  });

  test('an entry with a count gets the argument n', () {
    expect(english.message(Issue(const PayloadTooLarge(1))), 'At most 1 byte, please');
    expect(english.message(Issue(const PayloadTooLarge(20))), 'At most 20 bytes, please');
  });

  test('an entry gets only the arguments that it takes', () {
    expect(english.message(Issue(const MethodNotAllowed('PUT', ['GET']))), 'No PUT here');
  });

  test('an entry that takes an argument with no value uses the fallback', () {
    final issue = Issue(const NotFound('note'));
    expect(english.message(issue), cadence.message(issue));
  });

  test('a key with no entry uses the fallback', () {
    final issue = Issue(const UnknownField('extra'));
    expect(english.message(issue), cadence.message(issue));
    expect(english.title(500), cadence.title(500));
  });

  test('a domain kind uses its code and its params', () {
    expect(english.message(Issue(const _SkuTaken('A-1'))), 'The SKU A-1 is taken');
  });

  test('an entry with a typed placeholder gets a number, and a wrong type uses the fallback', () {
    final entries = <String, Object>{
      'cadence.tooSmallValueAtLeast': ({required num limit}) => 'Mindestens $limit',
      'cadence.required': ({required DateTime at}) => 'Never',
    };
    final typed = SlangIssueMessages((path) => entries[path]);
    expect(typed.message(Issue(const TooSmall(Bound(measure: .value, limit: 5)))), 'Mindestens 5');
    final required = Issue(const Required());
    expect(typed.message(required), cadence.message(required));
  });

  test('a domain kind with many params calls its entry a small number of times', () {
    var calls = 0;
    final entries = <String, Object>{
      'shop.many': ({required String a}) {
        calls++;
        return 'Only $a';
      },
    };
    final messages = SlangIssueMessages((path) => entries[path], prefix: '');
    final issue = Issue(const _Many());
    expect(messages.message(issue), 'Only 1');
    expect(calls, 1);
  });

  test('a title uses the key of its status', () {
    expect(english.title(404), 'Nothing here');
  });

  test('the prefix is the namespace of the entries', () async {
    final root = await SlangIssueMessages.of(_Locale.en, prefix: '');
    expect(root.message(Issue(const Required())), cadence.message(Issue(const Required())));
  });

  group('slangLanguages', () {
    late Languages languages;
    setUpAll(() async => languages = await slangLanguages(_Locale.values, base: _Locale.en));

    test('the base locale gives the default messages and the default language', () {
      expect(languages.defaultLanguage, 'en');
      expect(languages.messages.message(Issue(const Required())), 'This is needed');
      expect(languages.others.keys, ['de']);
    });

    test('another locale falls back to the base locale, then to English', () {
      final german = languages.others['de']!;
      expect(german.message(Issue(const Required())), 'Erforderlich');
      expect(german.message(Issue(const PayloadTooLarge(2))), 'At most 2 bytes, please');
      final issue = Issue(const UnknownField('extra'));
      expect(german.message(issue), cadence.message(issue));
    });
  });
}
