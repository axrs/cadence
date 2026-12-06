import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class _SkuTaken extends DomainIssue {
  const _SkuTaken(this.sku);

  final String sku;

  static const info = IssueInfo<_SkuTaken>('shop.sku_taken', status: 409);

  @override
  IssueInfo<_SkuTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => {'sku': sku, 'note': null};
}

/// Renders a template as Slang does: a placeholder takes its argument, and a plural map takes the form of `n`.
String _render(MessageKey key) {
  final template = englishMessageTemplates[key.key];
  final text = switch (template) {
    final String text => text,
    final Map<String, String> forms => forms[key.args['n'] == 1 ? 'one' : 'other']!,
    _ => fail('no template for ${key.key}'),
  };
  return text.replaceAllMapped(RegExp(r'\{(\w+)\}'), (match) => '${key.args[match[1]] ?? fail('no ${match[1]}')}');
}

void main() {
  const english = EnglishIssueMessages();
  final kinds = <IssueKind>[
    const Malformed('JSON'),
    const Malformed('JSON', offset: 12),
    const FieldNotSelectable('cost', ['name', 'price']),
    const PayloadTooLarge(1),
    const PayloadTooLarge(2048),
    const RequestTimedOut(Duration(milliseconds: 500)),
    const ResponseTooLarge(10),
    const UnsupportedMediaType(null, ['application/json']),
    const UnsupportedMediaType('text/xml', ['application/json']),
    const NotAcceptable('text/html', []),
    const NotImplemented('PURGE'),
    const MethodNotAllowed('PUT', ['GET', 'HEAD']),
    const AuthenticationRequired(),
    const InsufficientUserAuthentication(Duration(seconds: 1)),
    const InsufficientScope(['notes:write'], []),
    const Forbidden(),
    const Forbidden(permission: 'notes.delete'),
    const PaymentRequired(),
    const PaymentRequired(plan: 'pro'),
    const CrossSiteRequest(site: 'cross-site'),
    const RateLimited(
      policy: 'burst',
      limit: 10,
      window: Duration(minutes: 1),
      retryAfter: Duration(milliseconds: 1500),
    ),
    QuotaExceeded(policy: 'daily', limit: 100, resetsAt: DateTime.utc(2026, 12, 12)),
    const Required(),
    const UnknownField('extra'),
    const TypeMismatch(expected: .integer, received: .string),
    const TypeMismatch(expected: .nullValue, received: .string),
    const NullNotAllowed(),
    const TooSmall(Bound(measure: .length, limit: 1)),
    const TooSmall(Bound(measure: .length, limit: 3)),
    const TooSmall(Bound(measure: .value, limit: 2.0, inclusive: false)),
    const TooLarge(Bound(measure: .items, limit: 5)),
    const TooLarge(Bound(measure: .scale, limit: 2, inclusive: false)),
    const NotMultipleOf(0.5),
    const InvalidFormat(.email),
    const InvalidFormat(.apiVersion),
    const InvalidFormat(Format.pattern('order_id')),
    const NotOneOf(['a', 'b']),
    const DuplicateItem(2),
    const DuplicateItem(2, by: 'sku'),
    const Inconsistent(['from', 'to'], 'from_before_to'),
    const InvalidImage(),
    const TooDeep(1),
    const InvalidCursor(),
    const CursorMismatch('sort'),
    const TooManyIssues(100),
    const NotFound('note'),
    const Conflict(),
    const Conflict(reason: 'The note is locked'),
    const PreconditionFailed('If-Match'),
    const UpstreamTimedOut('payments'),
    const UpstreamUnavailable('payments'),
    const VersionRequired(['the Api-Version header', 'the path']),
    const Internal(),
  ];

  for (final kind in kinds) {
    test('the English template of the key of ${kind.code} gives the text of EnglishIssueMessages', () {
      final issue = Issue(kind);
      expect(_render(MessageKey.of(issue)), english.message(issue));
    });
  }

  for (final status in [400, 404, 418, 429, 500, 507]) {
    test('the English template of the title of the status $status gives the same text', () {
      expect(englishMessageTemplates[MessageKey.title(status).key], english.title(status));
    });
  }

  test('a status with no title of its own has the key titleClient or titleServer', () {
    expect(MessageKey.title(418).key, 'titleClient');
    expect(MessageKey.title(507).key, 'titleServer');
  });

  test('a domain kind has its code as the key, and its params with no null as the arguments', () {
    expect(MessageKey.of(Issue(const _SkuTaken('A-1'))), const MessageKey('shop.sku_taken', args: {'sku': 'A-1'}));
  });

  test('a count is the argument n, so a translation file can give plural forms', () {
    expect(MessageKey.of(Issue(const PayloadTooLarge(3))), const MessageKey('payloadTooLarge', args: {'n': 3}));
    expect(MessageKey.of(Issue(const TooSmall(Bound(measure: .length, limit: 3.0)))).args, {'n': 3});
  });

  test('a large whole limit is not clamped to the range of an int', () {
    final key = MessageKey.of(Issue(const TooLarge(Bound(measure: .value, limit: 1e21))));
    expect(key.args.values.single, isNot(contains('9223372036854775807')));
  });
}
