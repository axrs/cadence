import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const pin = SensitiveField(TextRule(minLength: 4, maxLength: 6));
const standard = Redaction.standard();

Issue recorded(IssuePath at, Object? value) => Issue(const InvalidFormat(.uuid), at: at, received: Recorded(value));

Object? receivedOf(Issue issue) => Problem.issueToData(standard.issue(issue))['received'];

/// Returns a logger and the list of the lines that it writes.
(Logger, List<String>) capture({Redaction redaction = standard}) {
  final lines = <String>[];
  return (Logger(write: lines.add, clock: () => DateTime.utc(2026, 12, 7), redaction: redaction), lines);
}

/// A map with a text of [length] characters at the top and at depth, and the other values.
///
/// If [bounded] is true, the texts have the bounded form of the standard redaction.
Map<String, Object?> longValues(DataTimestamp at, int length, {bool bounded = false}) {
  String text(String char) => bounded ? '${char * 256}… ($length characters)' : char * length;
  return {
    'long': text('x'),
    'list': [
      {'deep': text('y')},
    ],
    'n': 1,
    'b': true,
    'null': null,
    'at': at,
  };
}

/// The issues of a request with a secret header and a bad pin.
Issues secretIssues() => Issues.of(
  recorded(IssuePath.header / 'authorization', 'Bearer s3cr3t'),
  rest: [...?pin.parse('12').issuesOrNull?.prefixed(const FieldKey('pin')).under(.body)],
);

/// A trace of a failed request with the [issues] and a long note.
DecisionTrace secretTrace(Issues issues) =>
    (TraceRecorder(requestId: const RequestId('req_1'), startedAt: DateTime.utc(2026), clock: () => Duration.zero)
          ..visit(.fromContent, .fail, issues: issues)
          ..note('blob', 'z' * 1000))
        .finish(status: 500, terminalNode: .safetyNet);

void main() {
  group('Redaction.text', () {
    test('a text at the limit does not change', () {
      expect(standard.text('a' * 256), 'a' * 256);
    });

    test('cuts a longer text, and keeps the length of the original text', () {
      expect(standard.text('a' * 300), '${'a' * 256}… (300 characters)');
    });

    test('counts characters, not code units', () {
      const short = Redaction.standard(maxValueLength: 2);
      expect(short.text('😀😀'), '😀😀');
      expect(short.text('😀😀😀'), '😀😀… (3 characters)');
    });
  });

  group('the extra names', () {
    const extra = Redaction.standard(extraHeaders: {'x-shop-token'}, extraQueryParams: {'access_token'});

    test('add to the standard names, and keep them', () {
      expect(
        [extra.redactsHeader('X-Shop-Token'), extra.redactsHeader('authorization'), extra.redactsHeader('cookie')],
        [true, true, true],
      );
      expect([extra.redactsQueryParam('access_token'), extra.redactsQueryParam('token')], [true, true]);
      expect(extra.allHeaders, containsAll(['x-shop-token', ...Redaction.standardHeaders]));
    });

    test('headers: replaces the standard names', () {
      const replaced = Redaction.standard(headers: {'x-shop-token'});
      expect([replaced.redactsHeader('x-shop-token'), replaced.redactsHeader('authorization')], [true, false]);
    });

    test('a rule with a namespace keeps the extra names', () {
      final shop = extra.withNamespace('shop');
      expect([...shop.extraHeaders, ...shop.extraQueryParams], ['x-shop-token', 'access_token']);
    });
  });

  group('Redaction.namespace', () {
    final issues = Issues.of(Issue(const NotFound('note', id: 'nte_1')));

    test('the standard rule gives the codes of the framework with cadence', () {
      expect(standard.codes(issues), ['cadence.not_found']);
      expect((standard.apply(issues)! as List).single, containsPair('code', 'cadence.not_found'));
    });

    test('a rule with a namespace keeps the other settings', () {
      final shop = const Redaction.standard(maxValueLength: 9).withNamespace('shop');
      expect((shop.namespace, shop.maxValueLength), ('shop', 9));
    });

    test('a rule with a namespace gives the code that a client sees', () {
      final shop = const Redaction.standard().withNamespace('shop');
      expect(shop.codes(issues), ['shop.not_found']);
      expect((shop.apply(issues)! as List).single, containsPair('code', 'shop.not_found'));
    });

    test('the namespace of an observability goes to its redaction', () {
      expect(const Observability.stdout().withNamespace('shop').redaction.namespace, 'shop');
    });

    test('App.build gives the namespace of the app to the redaction of its telemetry', () {
      final app = App.build<Object?, Object?>(
        routes: const [],
        root: null,
        work: const UnitOfWork.none(reason: 'a test'),
        namespace: 'shop',
      ).valueOrNull!;
      expect(app.observability.redaction.namespace, 'shop');
    });
  });

  group('Redaction.issue', () {
    for (final name in ['Authorization', 'cookie', 'set-cookie', 'x-api-key', 'proxy-authorization']) {
      test('redacts the standard header $name, and keeps its name in the pointer', () {
        final issue = standard.issue(recorded(IssuePath.header / name, 'secret-value'));
        expect(issue.received, isA<Redacted>().having((r) => r.length, 'length', 12));
        expect(issue.pointer, '/header/$name');
      });
    }

    test('keeps the value of another header, bounded', () {
      expect(receivedOf(recorded(IssuePath.header / 'x-request-id', 'abc')), 'abc');
      expect(receivedOf(recorded(IssuePath.header / 'x-request-id', 'a' * 300)), '${'a' * 256}… (300 characters)');
    });

    test('redacts each cookie', () {
      expect(standard.issue(recorded(IssuePath.cookie / 'theme', 'dark')).received, isA<Redacted>());
    });

    test('redacts the standard query parameters only', () {
      expect(standard.issue(recorded(IssuePath.query / 'token', 't_1')).received, isA<Redacted>());
      expect(standard.issue(recorded(IssuePath.query / 'page', 2)).received, isA<Recorded>());
    });

    test('a value that is not a text is redacted without a length', () {
      expect(standard.issue(recorded(IssuePath.query / 'key', 42)).received, const TypeMatcher<Redacted>());
      expect((standard.issue(recorded(IssuePath.query / 'key', 42)).received as Redacted).length, isNull);
    });

    test('accepts more names', () {
      const custom = Redaction.standard(headers: {'x-tenant-secret'}, queryParams: {'sig'});
      expect(custom.issue(recorded(IssuePath.header / 'X-Tenant-Secret', 's')).received, isA<Redacted>());
      expect(custom.issue(recorded(IssuePath.query / 'sig', 's')).received, isA<Redacted>());
      expect(custom.issue(recorded(IssuePath.query / 'token', 's')).received, isA<Recorded>());
    });

    group('a rule with matchers', () {
      const custom = Redaction.standard(
        headerMatchers: [NameMatcher.prefix('X-Secret-')],
        queryParamMatchers: [
          NameMatcher.exact('access_token'),
          NameMatcher.suffix('_key'),
          NameMatcher.custom(_internal),
        ],
      );

      for (final (name, path, redacted) in [
        ('a header with the prefix', IssuePath.header / 'x-secret-tenant', true),
        ('a header with the prefix in another case', IssuePath.header / 'X-SECRET-ID', true),
        ('another header', IssuePath.header / 'x-public', false),
        ('the exact query parameter in another case', IssuePath.query / 'Access_Token', true),
        ('a query parameter that starts with an exact name', IssuePath.query / 'access_token_hint', false),
        ('a query parameter with the suffix', IssuePath.query / 'stripe_key', true),
        ('a query parameter that the custom matcher finds', IssuePath.query / 'internal.ref', true),
        ('a standard query parameter', IssuePath.query / 'token', true),
        ('another query parameter', IssuePath.query / 'page', false),
        ('a query parameter with the prefix of a header matcher', IssuePath.query / 'x-secret-tenant', false),
      ]) {
        test('${redacted ? 'redacts' : 'keeps'} $name', () {
          expect(custom.issue(recorded(path, 's')).received, redacted ? isA<Redacted>() : isA<Recorded>());
        });
      }
    });

    test('a custom matcher that throws redacts the value', () {
      const custom = Redaction.standard(queryParamMatchers: [NameMatcher.custom(_throws)]);
      expect(custom.redactsQueryParam('page'), isTrue);
      expect(const NameMatcher.custom(_throws).toString(), 'NameMatcher.custom');
      expect(const NameMatcher.suffix('_key').toString(), 'NameMatcher.suffix(_key)');
    });

    test('applies to the causes', () {
      final union = Issue(
        const NoVariantMatched(),
        at: IssuePath.header / 'authorization',
        causes: Issues.of(
          recorded(IssuePath.header / 'authorization', 'Bearer x'),
          rest: [
            recorded(IssuePath.body / 'note', 'n' * 300),
          ],
        ),
      );
      final causes = standard.issue(union).causes!.toList();
      expect(causes[0].received, isA<Redacted>());
      expect((causes[1].received as Recorded).value, '${'n' * 256}… (300 characters)');
    });

    test('keeps the code, the params, the hint and the severity', () {
      final issue = Issue(
        const InvalidFormat(.uuid),
        at: IssuePath.header / 'authorization',
        severity: .warning,
        received: const Recorded('x'),
        hint: const Expected('Bearer <token>'),
      );
      final data = Problem.issueToData(standard.issue(issue));
      expect(data, {
        'code': 'cadence.invalid_format',
        'source': 'header',
        'pointer': '/header/authorization',
        'params': {'format': 'uuid'},
        'hint': {'expected': 'Bearer <token>'},
        'severity': 'warning',
      });
    });
  });

  group('Redaction.apply', () {
    test('bounds each text at any depth, and keeps the other values', () {
      final at = DataTimestamp(DateTime.utc(2026));
      expect(standard.apply(longValues(at, 257)), longValues(at, 257, bounded: true));
    });

    test('renders an issue and issues as problem issues, after redaction', () {
      final issue = recorded(IssuePath.header / 'authorization', 'Bearer secret');
      expect(standard.apply(issue), Problem.issueToData(standard.issue(issue)));
      expect(standard.apply(Issues.of(issue)), [Problem.issueToData(standard.issue(issue))]);
      expect(Data.debug(standard.apply(issue)), isNot(contains('secret')));
    });

    test('a value that is not Data becomes its debug form, bounded', () {
      const short = Redaction.standard(maxValueLength: 10);
      expect(short.apply(StateError('bad')), '${'<not data: StateError>'.substring(0, 10)}… (22 characters)');
    });
  });

  group('the pass before each log sink', () {
    group('a log line of a field and of a trace with secrets', () {
      late List<String> lines;
      setUp(() {
        final issues = secretIssues();
        final (logger, captured) = capture();
        logger.warn('failed', fields: {'issues': issues});
        RequestSummary.of(secretTrace(issues)).writeTo(logger);
        lines = captured;
      });

      test('does not contain a secret', () {
        expect(lines, everyElement(allOf(isNot(contains('s3cr3t')), isNot(contains('"12"')))));
      });

      test('bounds a long note of the trace', () {
        expect(lines, everyElement(isNot(contains('z' * 257))));
        final steps = (jsonDecode(lines.last) as Map<String, Object?>)['trace']! as Map<String, Object?>;
        final note = (steps['steps']! as List<Object?>)[1]! as Map<String, Object?>;
        expect(note['value'], '${'z' * 256}… (1000 characters)');
      });
    });

    test('a trace gives redacted Data by default', () {
      final trace =
          (TraceRecorder(requestId: const RequestId('r'), clock: () => Duration.zero)..visit(
                .fromContent,
                .fail,
                issues: Issues.of(recorded(IssuePath.cookie / 'session', 'abc')),
              ))
              .finish(status: 400, terminalNode: .fromContent);
      expect(Data.debug(trace.toData()), isNot(contains('abc')));
    });

    test('a child logger keeps the redaction', () {
      final (logger, lines) = capture(redaction: const Redaction.standard(maxValueLength: 3));
      logger.child({'requestId': 'r'}).info('x', fields: {'v': 'abcdef'});
      expect(jsonDecode(lines.single), containsPair('v', 'abc… (6 characters)'));
    });

    test('Observability gives a logger with its redaction', () {
      final lines = <String>[];
      final observability = Observability(
        logs: LogPolicy.json(write: lines.add),
        redaction: const Redaction.standard(maxValueLength: 1),
      );
      observability.logger().info('x', fields: {'v': 'ab'});
      expect(jsonDecode(lines.single), containsPair('v', 'a… (2 characters)'));
      expect(const Observability.stdout().redaction.maxValueLength, 256);
    });
  });
}

bool _internal(String name) => name.startsWith('internal.');

bool _throws(String name) => throw StateError(name);
