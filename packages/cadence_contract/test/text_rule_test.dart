import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';

const sku = TextRule(trim: true, minLength: 3, maxLength: 8, pattern: r'^[A-Z0-9-]+$', patternName: 'sku');
const tag = TextRule(trim: true, lowerCase: true, minLength: 1, maxLength: 4);
const https = TextRule.uri(schemes: {'https'}, maxLength: 30);

List<String> codes(Checked<Object?> result) => [for (final issue in result.issuesOrNull!) issue.code];

void main() {
  group('TextRule', () {
    test('gives the text', () {
      expect(sku.parse('AB-12').valueOrNull, 'AB-12');
      expect(const TextRule().parse('').valueOrNull, '');
    });

    test('trims, and then changes the text to lower case', () {
      expect(tag.parse('  Red ').valueOrNull, 'red');
    });

    test('a value that is not a text is a TypeMismatch, also under fromText', () {
      final issue = sku.parse(7).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TypeMismatch(expected: .string, received: .integer)));
      expect(issue.received, recorded(7));
      expect(codes(sku.parse(null, context: const ParseContext(coercion: .fromText))), [
        'cadence.type_mismatch',
      ]);
    });

    test('measures the length after the trim, in code points', () {
      expect(
        tag.parse('    ').issuesOrNull!.single.kind,
        sameKind(const TooSmall(Bound(measure: .length, limit: 1))),
      );
      expect(tag.parse('😀😀😀😀').valueOrNull, '😀😀😀😀');
      expect(tag.parse('😀😀😀😀😀').issuesOrNull!.single.params, {'measure': 'length', 'limit': 4, 'inclusive': true});
    });

    test('collects the length issue and the pattern issue', () {
      final issues = sku.parse('a').issuesOrNull!;
      expect(issues.map((i) => i.code), ['cadence.too_small', 'cadence.invalid_format']);
      expect(issues.last.params, {'format': 'pattern', 'name': 'sku'});
      expect(issues.last.received, recorded('a'));
    });

    test('a text that is too long gets only the length issue, and the pattern does not run', () {
      // A pattern that takes quadratic time. On a text of 200,000 characters, it takes minutes.
      const trimmed = TextRule(maxLength: 64, pattern: r'^\s*(.*?)\s*$', patternName: 'trimmed');
      final long = 'a${' ' * 200000}b\n';
      final watch = Stopwatch()..start();
      final issues = trimmed.parse(long).issuesOrNull!;
      expect(issues.map((i) => i.code), ['cadence.too_large']);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('the pointer of an issue is the field of the rule', () {
      final issues = sku.parse('a').issuesOrNull!.prefixed(const FieldKey('sku')).under(.body);
      expect(issues.map((i) => i.pointer), ['/body/sku', '/body/sku']);
    });

    test('describes its constraints', () {
      expect(
        sku.describe().toData(),
        {
          'type': 'string',
          'constraints': {
            'trim': true,
            'minLength': 3,
            'maxLength': 8,
            'pattern': r'^[A-Z0-9-]+$',
            'patternName': 'sku',
          },
        },
      );
      expect(
        const TextRule(description: 'A name', examples: ['Ada']).describe().toData(),
        {
          'type': 'string',
          'description': 'A name',
          'examples': ['Ada'],
        },
      );
    });
  });

  group('TextRule.uri', () {
    test('gives an absolute URI with a permitted scheme', () {
      expect(https.parse('https://example.com/a.png').valueOrNull, 'https://example.com/a.png');
      expect(const TextRule.uri().parse('mailto:ada@example.com').valueOrNull, 'mailto:ada@example.com');
      expect(https.isUri, isTrue);
      expect(sku.isUri, isFalse);
    });

    test('a character that RFC 3986 does not allow is an InvalidFormat, also with CR and LF', () {
      for (final text in [
        'https://a.com/x\r\nSet-Cookie: a=b',
        'http://a.com/a b',
        'https://a.com/<script>',
        'mailto:a b',
        'https://a.com/"q"',
        'https://a.com/{x}|^`\\',
        'https://a.com/\x7F',
      ]) {
        expect(
          const TextRule.uri().parse(text).issuesOrNull!.single.kind,
          sameKind(const InvalidFormat(.uri)),
          reason: text,
        );
      }
      expect(const TextRule.uri().parse('https://a.com/a%20b?q=1#f').valueOrNull, 'https://a.com/a%20b?q=1#f');
    });

    test('a relative URI or an http URI without a host is an InvalidFormat', () {
      for (final text in ['/a.png', 'example.com', 'https://', 'https:///a', '']) {
        expect(https.parse(text).issuesOrNull!.single.kind, sameKind(const InvalidFormat(.uri)), reason: text);
      }
    });

    test('a scheme that is not permitted is an InvalidFormat with the permitted schemes', () {
      final issue = https.parse('http://example.com').issuesOrNull!.single;
      expect(issue.kind, sameKind(const InvalidFormat(.uri)));
      expect(issue.hint, isA<AllowedValues>().having((h) => h.values, 'values', ['https']));
    });

    test('collects the length issue and the format issue', () {
      expect(codes(https.parse('ftp://example.com/a/very/long/path')), ['cadence.too_large', 'cadence.invalid_format']);
    });

    test('describes its format and its schemes', () {
      expect(https.describe().toData(), {
        'type': 'string',
        'constraints': {
          'maxLength': 30,
          'format': 'uri',
          'schemes': ['https'],
        },
      });
    });
  });
}
