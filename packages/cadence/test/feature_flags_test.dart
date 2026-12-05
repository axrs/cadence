import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The flags of the tests.
abstract final class FeatureFlagsTest {
  /// A `bool` flag that is off by default.
  static const newGreeting = FeatureFlag('new-greeting', false);

  /// A `String` flag with a default variant.
  static const tone = FeatureFlag('tone', 'plain');

  /// An `int` flag.
  static const limit = FeatureFlag('limit', 10);

  /// The contract of the greeting.
  static const greeting = Contract<String>(name: 'Greeting', schema: TextRule(), toData: _text);

  static String _text(String text) => text;

  /// `GET /greet`.
  static const greet = Endpoint.get(
    '/greet',
    name: 'Greet',
    incoming: RequestContract(name: 'IncomingGreet', read: _readNothing),
    authentication: .none,
    responses: {200: ResponseSpec.of(greeting)},
  );

  /// `GET /beta`, which the flag `beta` turns on.
  static const beta = Endpoint.get(
    '/beta',
    name: 'Beta',
    incoming: RequestContract(name: 'IncomingBeta', read: _readNothing),
    authentication: .none,
    responses: {200: ResponseSpec.of(greeting)},
    flag: betaFlag,
  );

  /// The flag of `Beta`.
  static const betaFlag = FeatureFlag('beta', false);
}

/// Gives a greeting that depends on the flags.
final class GreetHandler extends ActionHandler<int> {
  const GreetHandler();

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    final greeting = ctx.flags.isOn(FeatureFlagsTest.newGreeting) ? 'Kia ora' : 'Hello';
    final text = '$greeting, ${ctx.flags.variant(FeatureFlagsTest.tone)}';
    return Reply.ok(FeatureFlagsTest.greeting.of(text));
  }
}

Checked<int> _readNothing(RequestReader r) => r.build(() => 0);

void main() {
  group('FlagSnapshot', () {
    const context = FlagContext();

    test('a fixed source gives its values, and a flag that it does not know has its fallback', () async {
      final snapshot = (await const FlagSource.fixed({'new-greeting': true, 'tone': 'warm'}).read()).valueOrNull!;
      expect(snapshot.isOn(FeatureFlagsTest.newGreeting, context: context), isTrue);
      expect(snapshot.variant(FeatureFlagsTest.tone, context: context), 'warm');
      expect(snapshot.variant(FeatureFlagsTest.limit, context: context), 10);
    });

    test('a whole number is a value of a double flag', () async {
      const ratio = FeatureFlag<double>('ratio', 0.5);
      final snapshot = (await const FlagSource.fixed({'ratio': 1}).read()).valueOrNull!;
      expect(snapshot.variant(ratio, context: context), 1.0);
    });

    test('a value of another type has the fallback', () async {
      final snapshot = (await const FlagSource.fixed({'new-greeting': 3, 'limit': true}).read()).valueOrNull!;
      expect(snapshot.isOn(FeatureFlagsTest.newGreeting, context: context), isFalse);
      expect(snapshot.variant(FeatureFlagsTest.limit, context: context), 10);
    });

    test('the environment gives texts, and each text becomes the type of the fallback', () async {
      final source = FlagSource.environment({'FLAG_NEW_GREETING': 'on', 'FLAG_TONE': 'warm', 'FLAG_LIMIT': '25'});
      final snapshot = (await source.read()).valueOrNull!;
      expect(snapshot.isOn(FeatureFlagsTest.newGreeting, context: context), isTrue);
      expect(snapshot.variant(FeatureFlagsTest.tone, context: context), 'warm');
      expect(snapshot.variant(FeatureFlagsTest.limit, context: context), 25);
      final wrong = (await FlagSource.environment({'FLAG_LIMIT': 'many'}).read()).valueOrNull!;
      expect(wrong.variant(FeatureFlagsTest.limit, context: context), 10);
    });

    test('the environment can have another prefix', () async {
      final source = FlagSource.environment({'SHOP_NEW_GREETING': 'true'}, prefix: 'SHOP_');
      expect((await source.read()).valueOrNull!.isOn(FeatureFlagsTest.newGreeting, context: context), isTrue);
    });
  });

  group('ctx.flags', () {
    test('a handler reads the flags of the source for each request', () async {
      final flags = MkFlags(values: {'tone': 'warm'});
      final app = MkApp(
        routes: [Route.of(FeatureFlagsTest.greet, (_) => const GreetHandler())],
        deps: 'deps',
        flags: flags,
      );
      expect(await app.send(MkRequest.get('/greet')), hasData('Hello, warm'));
      flags.set(FeatureFlagsTest.newGreeting, true);
      expect(await app.send(MkRequest.get('/greet')), hasData('Kia ora, warm'));
    });

    test('each evaluation is a note in the trace', () async {
      final app = MkApp(
        routes: [Route.of(FeatureFlagsTest.greet, (_) => const GreetHandler())],
        deps: 'deps',
        flags: MkFlags(values: {'new-greeting': true}),
      );
      final res = await app.send(MkRequest.get('/greet'));
      expect(res.trace, hasNote('flag', {'name': 'new-greeting', 'value': true, 'fallback': false}));
      expect(res.trace, hasNote('flag', {'name': 'tone', 'value': 'plain', 'fallback': true}));
    });

    test('if the source fails, each flag has its fallback, the request passes, and the app logs a warning', () async {
      final flags = MkFlags(values: {'new-greeting': true})..fail();
      final app = MkApp(
        routes: [Route.of(FeatureFlagsTest.greet, (_) => const GreetHandler())],
        deps: 'deps',
        flags: flags,
      );
      expect(await app.send(MkRequest.get('/greet')), hasData('Hello, plain'));
      expect(app.logs, anyElement(hasLog(level: LogLevel.warn, message: 'flags.read_failed')));
    });

    test('with no source, and in a context that a test makes, each flag has its fallback', () async {
      final app = MkApp(routes: [Route.of(FeatureFlagsTest.greet, (_) => const GreetHandler())], deps: 'deps');
      expect(await app.send(MkRequest.get('/greet')), hasData('Hello, plain'));
      final ctx = RequestContext(requestId: const RequestId('req_1'), endpoint: FeatureFlagsTest.greet);
      expect(ctx.flags.isOn(FeatureFlagsTest.newGreeting), isFalse);
    });
  });

  group('Endpoint.flag', () {
    late MkFlags flags;
    late MkApp<String> app;

    setUp(() {
      flags = MkFlags();
      app = MkApp(
        routes: [Route.of(FeatureFlagsTest.beta, (_) => const GreetHandler())],
        deps: 'deps',
        flags: flags,
      );
    });

    test('if the flag is off, the endpoint answers 404, as a route that is not there', () async {
      final res = await app.send(MkRequest.get('/beta'));
      expect(res, allOf(hasStatus(404), hasIssue(code: 'cadence.not_found')));
      expect(res.trace, haltedAt(.isFeatureOn));
    });

    test('if the flag is on, the request goes on to the handler', () async {
      flags.set(FeatureFlagsTest.betaFlag, true);
      final res = await app.send(MkRequest.get('/beta'));
      expect(res, hasData('Hello, plain'));
      expect(res.trace, visited([.isAuthorized, .isFeatureOn, .handle]));
    });

    test('the endpoint documents NotFound, and the listing of the routes names the flag', () {
      expect(FeatureFlagsTest.beta.impliedIssues, contains(NotFound.info));
      final entry = RouteEntry.of(FeatureFlagsTest.beta);
      expect(entry.toData(), containsPair('flag', 'beta'));
      expect(RouteListing([entry]).toString(), contains('Routes behind a feature flag:\n  GET /beta (flag: beta)'));
    });
  });
}
