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

    test('a value that is not a text is a TypeMismatch', () {
      final issue = sku.parse(7).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TypeMismatch(expected: .string, received: .integer)));
      expect(issue.received, recorded(7));
    });

    test('null is a TypeMismatch also under fromText', () {
      expect(codes(sku.parse(null, context: const ParseContext(coercion: .fromText))), [
        'cadence.type_mismatch',
      ]);
    });

    test('measures the length after the trim', () {
      expect(
        tag.parse('    ').issuesOrNull!.single.kind,
        sameKind(const TooSmall(Bound(measure: .length, limit: 1))),
      );
    });

    test('measures the length in code points', () {
      expect(tag.parse('😀😀😀😀').valueOrNull, '😀😀😀😀');
      expect(tag.parse('😀😀😀😀😀').issuesOrNull!.single.params, {'measure': 'length', 'limit': 4, 'inclusive': true});
    });

    test('collects the length issue and the pattern issue', () {
      final issues = sku.parse('a').issuesOrNull!;
      expect(issues.map((i) => i.code), ['cadence.too_small', 'cadence.invalid_format']);
      expect(issues.last.params, {'format': 'pattern', 'name': 'sku'});
      expect(issues.last.received, recorded('a'));
    });

    test('a text that is too long gets only the length issue, because the pattern does not run', () {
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
    });

    test('describes its description and its examples', () {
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
    });

    test('permits each scheme by default', () {
      expect(const TextRule.uri().parse('mailto:ada@example.com').valueOrNull, 'mailto:ada@example.com');
    });

    test('isUri is true only for a URI rule', () {
      expect(https.isUri, isTrue);
      expect(sku.isUri, isFalse);
    });

    for (final (name, text) in [
      ('CR and LF', 'https://a.com/x\r\nSet-Cookie: a=b'),
      ('a space in the path', 'http://a.com/a b'),
      ('angle brackets', 'https://a.com/<script>'),
      ('a space in a mailto URI', 'mailto:a b'),
      ('quotes', 'https://a.com/"q"'),
      ('braces, a bar, a caret, a backtick and a backslash', 'https://a.com/{x}|^`\\'),
      ('DEL', 'https://a.com/\x7F'),
    ]) {
      test('a URI with $name, which RFC 3986 does not allow, is an InvalidFormat', () {
        expect(const TextRule.uri().parse(text).issuesOrNull!.single.kind, sameKind(const InvalidFormat(.uri)));
      });
    }

    test('accepts a percent escape, a query and a fragment', () {
      expect(const TextRule.uri().parse('https://a.com/a%20b?q=1#f').valueOrNull, 'https://a.com/a%20b?q=1#f');
    });

    for (final text in ['/a.png', 'example.com', 'https://', 'https:///a', '']) {
      test('"$text" is relative or has no host, so it is an InvalidFormat', () {
        expect(https.parse(text).issuesOrNull!.single.kind, sameKind(const InvalidFormat(.uri)));
      });
    }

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
