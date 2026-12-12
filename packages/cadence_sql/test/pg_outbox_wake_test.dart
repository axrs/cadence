@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/sql_files.dart';

/// An event that goes to a broker.
final class Pinged {
  const Pinged(this.id);
  final String id;

  static const contract = Contract<Pinged>(name: 'Pinged', schema: ObjectRule(_read), toData: _toData);

  static Checked<Pinged> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1));
    return f.build(() => Pinged(id.value));
  }

  static Object? _toData(Pinged e) => {'id': e.id};
}

var _count = 0;

EffectEnvelope _envelope() {
  final id = 'eff_${++_count}';
  return EffectEnvelope(
    effectId: EffectId(id),
    type: 'Pinged',
    data: {'id': id},
    eager: false,
    requestId: RequestId('req_$id'),
    endpoint: 'Ping',
    recordedAt: DateTime.now().toUtc().subtract(const Duration(seconds: 1)),
  );
}

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;
    late PgOutboxWake wake;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await applySqlFiles(pool, ['cadence_outbox.sql']);
      wake = (await PgOutboxWake.open(container.endpoint, sslMode: .disable)).valueOrNull!;
    });
    tearDownAll(() async {
      await wake.close();
      await pool.close();
      await container.stop();
    });

    /// Appends one entry in a transaction, and commits it or rolls it back.
    Future<void> append({bool commit = true, bool notify = true}) async {
      final tx = (await pool.begin(const WorkOptions())).valueOrNull!;
      expect(await PgOutboxStore(tx, notify: notify).append([_envelope()]), isPass());
      expect(await (commit ? tx.commit() : tx.rollback()), isPass());
    }

    /// Gives `true` if the wake gives a signal in [within].
    ///
    /// The default is long, because under the load of `task check` a signal took more than 2 s.
    Future<bool> signalled(Future<void> Function() action, {Duration within = const Duration(seconds: 10)}) async {
      final next = wake.signals.first.then((_) => true);
      await action();
      return next.timeout(within, onTimeout: () => false);
    }

    test('a committed append gives a signal; a rollback and notify: false give none', () async {
      expect(wake.listening, isTrue);
      expect(await signalled(append), isTrue);
      expect(await signalled(() => append(commit: false), within: const Duration(milliseconds: 300)), isFalse);
      expect(await signalled(() => append(notify: false), within: const Duration(milliseconds: 300)), isFalse);
    });

    test('with a poll of 30 s, the relay publishes a committed event long before the poll', () async {
      await pool.pool.execute('DELETE FROM cadence_outbox');
      final publisher = FakeEventPublisher();
      final published = Completer<void>();
      final worker = RelayWorker(
        _relayOf(pool, _Notify(publisher, published)),
        idle: const Duration(seconds: 30),
        wake: wake.signals,
      )..start();
      addTearDown(worker.stop);
      // Let the first claim find nothing, so the relay waits for its poll.
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final watch = Stopwatch()..start();
      await append();
      await published.future.timeout(const Duration(seconds: 20));
      watch.stop();
      // Alone, the test takes about 35 ms. Under the load of `task check`, it took up to 2.25 s. Each is far below the poll.
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)), reason: '${watch.elapsedMilliseconds} ms');
      expect(publisher.events.single.type, 'Pinged');
    });
  });
}

/// A relay of the outbox of [pool] that publishes each `Pinged` to [publisher].
OutboxRelay<PgPool, PgOutboxStore> _relayOf(PgPool pool, EventPublisher publisher) =>
    OutboxRelay<PgPool, PgOutboxStore>(
      root: pool,
      work: PgUnitOfWork<PgPool, PgOutboxStore, PgTx>(
        begin: (pool, options) => pool.begin(options),
        bind: (pool, tx, work) => PgOutboxStore(tx, work: work),
        commit: (tx) => tx.commit(),
        rollback: (tx) => tx.rollback(),
      ),
      outbox: (store) => store,
      effects: EffectRegistry<PgOutboxStore>([
        EffectRoute.publish<Pinged, PgOutboxStore>(
          Pinged.contract,
          publisher: (_) => publisher,
          topic: 'pings',
          source: '/test',
        ),
      ]),
    );

/// A publisher that completes [done] after the first event.
final class _Notify implements EventPublisher {
  _Notify(this.inner, this.done);
  final FakeEventPublisher inner;
  final Completer<void> done;

  @override
  Future<Checked<void>> publish(CloudEvent event) async {
    final result = await inner.publish(event);
    if (!done.isCompleted) done.complete();
    return result;
  }
}
