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
  return r.build(() => id());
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
  meta: RequestMeta(requestId: id, source: 'test'),
);

void main() {
  late _Clock clock;

  setUp(() => clock = _Clock());

  group('DebugHeader', () {
    test('a signed value is correct until it expires', () {
      final value = DebugHeader.sign('key-1', clock: clock, lifetime: const Duration(minutes: 5));
      expect(value, startsWith('${DateTime.utc(2026, 12, 8, 12, 5).millisecondsSinceEpoch ~/ 1000}.'));
      expect(DebugHeader.verify(value, ['key-1'], clock: clock), isTrue);
      clock.time = clock.time.add(const Duration(minutes: 5));
      expect(DebugHeader.verify(value, ['key-1'], clock: clock), isFalse);
    });

    test('a value with an other key, a changed expiry or no signature is not correct', () {
      final value = DebugHeader.sign('key-1', clock: clock);
      final expiry = value.split('.').first;
      expect(DebugHeader.verify(value, ['key-2'], clock: clock), isFalse);
      expect(
        DebugHeader.verify('${int.parse(expiry) - 60}.${value.split('.').last}', ['key-1'], clock: clock),
        isFalse,
      );
      expect(DebugHeader.verify(expiry, ['key-1'], clock: clock), isFalse);
      expect(DebugHeader.verify('$expiry.', ['key-1'], clock: clock), isFalse);
      expect(DebugHeader.verify('yes', ['key-1'], clock: clock), isFalse);
      expect(DebugHeader.verify(null, ['key-1'], clock: clock), isFalse);
      expect(DebugHeader.verify(value, const [], clock: clock), isFalse);
    });

    test('the old key works while the key changes, and a value is correct for 15 minutes at most', () {
      final old = DebugHeader.sign('key-1', clock: clock);
      expect(DebugHeader.verify(old, ['key-2', 'key-1'], clock: clock), isTrue);

      final long = DebugHeader.sign('key-1', clock: clock, lifetime: const Duration(days: 1));
      expect(long, old, reason: 'the lifetime is cut to 15 minutes');
      final later = DateTime.utc(2026, 12, 8, 13).millisecondsSinceEpoch ~/ 1000;
      final forged =
          '$later.${DebugHeader.sign('key-1', clock: _Clock()..time = DateTime.utc(2026, 12, 8, 12, 45)).split('.').last}';
      expect(
        DebugHeader.verify(forged, ['key-1'], clock: clock),
        isFalse,
        reason: 'it expires in more than 15 minutes',
      );
    });
  });

  test('the app keeps the trace of a request with a signed header, and ignores a header that is not signed', () async {
    final store = RingBufferTraceStore();
    final app = App.build<String, String>(
      routes: [
        Route<String, String>.of(
          const Endpoint<String>.get(
            '/products/:productId',
            name: 'GetProduct',
            incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
            authentication: Authentication.none,
            responses: {204: ResponseSpec.empty()},
          ),
          (_) => const _Empty(),
        ),
      ],
      root: 'root',
      work: const UnitOfWork.none(reason: 'test'),
      observability: Observability(
        logs: LogPolicy.json(write: (_) {}),
        traces: TracePolicy(
          store: store,
          keep: TraceSampling.rules([
            KeepWhen.debugHeader(keys: ['key-1'], clock: clock),
            KeepWhen.any(rate: 0),
          ]),
        ),
      ),
    ).valueOrNull!;
    for (final (id, debug) in [
      ('req_signed', DebugHeader.sign('key-1', clock: clock)),
      ('req_unsigned', '${clock.time.millisecondsSinceEpoch ~/ 1000 + 60}.forged'),
      ('req_none', null),
    ]) {
      final handled = await app.handle(_get(id, debug: debug));
      expect(handled.response.status, 204);
      await handled.afterResponse?.call();
    }
    expect([for (final trace in (await store.recent()).valueOrNull!) trace.requestId], ['req_signed']);
  });

  test('in a namespace, the rule reads the header of the namespace', () async {
    final store = RingBufferTraceStore();
    final app = App.build<String, String>(
      routes: [
        Route<String, String>.of(
          const Endpoint<String>.get(
            '/products/:productId',
            name: 'GetProduct',
            incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
            authentication: Authentication.none,
            responses: {204: ResponseSpec.empty()},
          ),
          (_) => const _Empty(),
        ),
      ],
      root: 'root',
      work: const UnitOfWork.none(reason: 'test'),
      observability: Observability(
        logs: LogPolicy.json(write: (_) {}),
        traces: TracePolicy(
          store: store,
          keep: TraceSampling.rules([
            KeepWhen.debugHeader(keys: ['key-1'], clock: clock, namespace: 'shop'),
            KeepWhen.any(rate: 0),
          ]),
        ),
      ),
    ).valueOrNull!;
    for (final (id, debug, header) in [
      ('req_signed', DebugHeader.sign('key-1', clock: clock), 'shop-debug'),
      ('req_default', DebugHeader.sign('key-1', clock: clock), 'cadence-debug'),
    ]) {
      final handled = await app.handle(_get(id, debug: debug, header: header));
      expect(handled.response.status, 204);
      await handled.afterResponse?.call();
    }
    expect([for (final trace in (await store.recent()).valueOrNull!) trace.requestId], ['req_signed']);
  });

  test('the standard redaction hides the value of the header', () {
    expect(Redaction.standardHeaders, contains(DebugHeader.name));
  });

  test('the name of the header has the namespace', () {
    expect(DebugHeader.nameIn('cadence'), DebugHeader.name);
    expect(DebugHeader.nameIn('shop'), 'shop-debug');
    expect(KeepWhen.debugHeader(keys: const ['key-1'], namespace: 'shop').description, 'signed shop-debug header');
  });

  test('the standard redaction hides the debug header of each namespace', () {
    for (final name in ['cadence-debug', 'shop-debug']) {
      final issue = Issue(
        const InvalidFormat(Format.uuid),
        at: IssuePath.header / name,
        received: const Recorded('secret'),
      );
      expect(const Redaction.standard().issue(issue).received, isA<Redacted>(), reason: name);
    }
  });
}
