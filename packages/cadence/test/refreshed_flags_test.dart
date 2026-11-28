import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The values of the tests.
abstract final class RefreshedFlagsTest {
  /// A `bool` flag that is off by default.
  static const beta = FeatureFlag('beta', false);

  /// The period of the refresh.
  static const every = Duration(seconds: 30);

  /// Gives the value of [beta] in the snapshot of [source].
  static Future<bool> betaOf(FlagSource source) async => switch (await source.read()) {
    Pass(:final value) => value.isOn(beta),
    Fail() => beta.fallback,
  };
}

void main() {
  late MkFlags remote;
  late MkClock clock;
  late MkLogger logs;
  late RefreshedFlags flags;

  setUp(() {
    remote = MkFlags(values: {'beta': true});
    clock = MkClock(DateTime.utc(2026));
    logs = MkLogger();
    flags = RefreshedFlags(remote, every: RefreshedFlagsTest.every, clock: clock, logger: logs.logger);
  });

  test('the first read waits for the remote source, and the next reads use the snapshot', () async {
    final values = [await RefreshedFlagsTest.betaOf(flags)];
    remote.set(RefreshedFlagsTest.beta, false);
    values.add(await RefreshedFlagsTest.betaOf(flags));
    expect([...values, remote.reads], [true, true, 1]);
  });

  test('after the period, a read gives the last snapshot and refreshes it in the background', () async {
    await flags.read();
    remote.set(RefreshedFlagsTest.beta, false);
    clock.advance(RefreshedFlagsTest.every);
    expect(await RefreshedFlagsTest.betaOf(flags), isTrue);
    await pumpEventQueue();
    expect(remote.reads, 2);
    expect(flags.refreshedAt, clock.now());
    expect(await RefreshedFlagsTest.betaOf(flags), isFalse);
  });

  test('a failed refresh keeps the last snapshot, and logs a warning', () async {
    await flags.read();
    remote.failing = true;
    clock.advance(RefreshedFlagsTest.every);
    expect(await flags.refresh(), isA<Pass<FlagSnapshot>>());
    expect(await RefreshedFlagsTest.betaOf(flags), isTrue);
    expect(logs.records, anyElement(hasLog(level: LogLevel.warn, message: 'flags.refresh_failed')));
    expect(remote.reads, 2);
  });

  test('if the first read fails, the source gives a Fail, and the next read tries again', () async {
    remote.failing = true;
    expect(await flags.read(), isA<Fail<FlagSnapshot>>());
    remote.failing = false;
    expect(await RefreshedFlagsTest.betaOf(flags), isTrue);
  });

  test('two reads at the same time share one refresh', () async {
    await Future.wait([flags.refresh(), flags.refresh()]);
    expect(remote.reads, 1);
  });
}
