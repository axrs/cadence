import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class _Clock implements Clock {
  DateTime time = DateTime.utc(2026, 12, 8, 12);

  @override
  DateTime now() => time;
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id.value);
}

final class _Empty extends ActionHandler<String> {
  const _Empty();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

RawRequest _get(String id, {String? debug, String header = 'cadence-debug'}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/products/prd_1'),
  headers: debug == null ? const Headers.empty() : Headers.of({header: debug}),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: RequestId(id), source: 'test'),
);

/// Builds an app with one route, which keeps a trace in the [store] only if the [rule] matches.
App<String, String> traceApp(TraceStore store, KeepWhen rule) => App.build<String, String>(
  routes: [
    Route<String, String>.of(
      const Endpoint<String>.get(
        '/products/:productId',
        name: 'GetProduct',
        incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
        authentication: .none,
        responses: {204: ResponseSpec.empty()},
      ),
      (_) => const _Empty(),
    ),
  ],
  root: 'root',
  work: const UnitOfWork.none(reason: 'test'),
  observability: Observability(
    logs: LogPolicy.json(write: (_) {}),
    traces: TracePolicy(store: store, keep: TraceSampling.rules([rule, KeepWhen.any(rate: 0)])),
  ),
).valueOrNull!;

void main() {
  late _Clock clock;

  setUp(() => clock = _Clock());

  group('DebugHeader', () {
    test('a signed value is correct until it expires', () {
      final value = DebugHeader.sign('debug-key-1-0123456', clock: clock, lifetime: const Duration(minutes: 5));
      expect(value, startsWith('${DateTime.utc(2026, 12, 8, 12, 5).millisecondsSinceEpoch ~/ 1000}.'));
      expect(DebugHeader.verify(['debug-key-1-0123456'], value, clock: clock), isTrue);
      clock.time = clock.time.add(const Duration(minutes: 5));
      expect(DebugHeader.verify(['debug-key-1-0123456'], value, clock: clock), isFalse);
    });

    group('a value is not correct', () {
      late String value;
      late String expiry;
      setUp(() {
        value = DebugHeader.sign('debug-key-1-0123456', clock: clock);
        expiry = value.split('.').first;
      });

      test('with another key', () {
        expect(DebugHeader.verify(['debug-key-2-0123456'], value, clock: clock), isFalse);
      });

      test('with a changed expiry', () {
        final changed = '${int.parse(expiry) - 60}.${value.split('.').last}';
        expect(DebugHeader.verify(['debug-key-1-0123456'], changed, clock: clock), isFalse);
      });

      test('with no keys', () {
        expect(DebugHeader.verify(const [], value, clock: clock), isFalse);
      });

      for (final (name, wrong) in <(String, String? Function(String))>[
        ('with only the expiry', (expiry) => expiry),
        ('with an empty signature', (expiry) => '$expiry.'),
        ('with no expiry', (_) => 'yes'),
        ('if it is null', (_) => null),
      ]) {
        test(name, () {
          expect(DebugHeader.verify(['debug-key-1-0123456'], wrong(expiry), clock: clock), isFalse);
        });
      }
    });

    for (final key in ['', 'short-key']) {
      test('the key "$key", with fewer than 16 bytes, is ignored, so it signs nothing', () {
        expect(DebugHeader.verify([key], DebugHeader.sign(key, clock: clock), clock: clock), isFalse);
      });
    }

    test('a short key does not stop a correct key', () {
      final value = DebugHeader.sign('debug-key-1-0123456', clock: clock);
      expect(DebugHeader.verify(['', 'debug-key-1-0123456'], value, clock: clock), isTrue);
    });

    test('the old key works while the key changes', () {
      final old = DebugHeader.sign('debug-key-1-0123456', clock: clock);
      expect(DebugHeader.verify(['debug-key-2-0123456', 'debug-key-1-0123456'], old, clock: clock), isTrue);
    });

    test('sign cuts a lifetime to 15 minutes', () {
      final long = DebugHeader.sign('debug-key-1-0123456', clock: clock, lifetime: const Duration(days: 1));
      expect(long, DebugHeader.sign('debug-key-1-0123456', clock: clock));
    });

    test('verify refuses a value that expires in more than 15 minutes', () {
      final later = DateTime.utc(2026, 12, 8, 13).millisecondsSinceEpoch ~/ 1000;
      final signature = DebugHeader.sign(
        'debug-key-1-0123456',
        clock: _Clock()..time = DateTime.utc(2026, 12, 8, 12, 45),
      ).split('.').last;
      expect(DebugHeader.verify(['debug-key-1-0123456'], '$later.$signature', clock: clock), isFalse);
    });
  });

  group('the app', () {
    Future<List<String>> kept(KeepWhen rule, List<(String, String?, String)> requests) async {
      final store = RingBufferTraceStore();
      final app = traceApp(store, rule);
      for (final (id, debug, header) in requests) {
        final handled = await app.handle(_get(id, debug: debug, header: header));
        await handled.afterResponse?.call();
      }
      return (await store.recent()).valueOrNull!.map((trace) => trace.requestId).toList();
    }

    test('keeps the trace of a request with a signed header, and ignores a header that is not signed', () async {
      final rule = KeepWhen.debugHeader(keys: ['debug-key-1-0123456'], clock: clock);
      final ids = await kept(rule, [
        ('req_signed', DebugHeader.sign('debug-key-1-0123456', clock: clock), 'cadence-debug'),
        ('req_unsigned', '${clock.time.millisecondsSinceEpoch ~/ 1000 + 60}.forged', 'cadence-debug'),
        ('req_none', null, 'cadence-debug'),
      ]);
      expect(ids, ['req_signed']);
    });

    test('in a namespace, reads the header of the namespace', () async {
      final rule = KeepWhen.debugHeader(keys: ['debug-key-1-0123456'], clock: clock, namespace: 'shop');
      final ids = await kept(rule, [
        ('req_signed', DebugHeader.sign('debug-key-1-0123456', clock: clock), 'shop-debug'),
        ('req_default', DebugHeader.sign('debug-key-1-0123456', clock: clock), 'cadence-debug'),
      ]);
      expect(ids, ['req_signed']);
    });
  });

  test('the standard redaction hides the value of the header', () {
    expect(Redaction.standardHeaders, contains(DebugHeader.name));
  });

  for (final (namespace, name) in [('cadence', DebugHeader.name), ('shop', 'shop-debug')]) {
    test('the name of the header in the namespace $namespace is $name', () {
      expect(DebugHeader.nameIn(namespace), name);
    });
  }

  test('the rule names the header of its namespace', () {
    expect(
      KeepWhen.debugHeader(keys: const ['debug-key-1-0123456'], namespace: 'shop').description,
      'signed shop-debug header',
    );
  });

  for (final name in ['cadence-debug', 'shop-debug']) {
    test('the standard redaction hides the debug header $name', () {
      final issue = Issue(const InvalidFormat(.uuid), at: IssuePath.header / name, received: const Recorded('secret'));
      expect(const Redaction.standard().issue(issue).received, isA<Redacted>());
    });
  }
}
