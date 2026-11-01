/// Tests the samples of the Server-Sent Events part of `guides/streaming.md`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/server_sent_events.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A store with the [changes]. If [failAfter] is not `null`, the store fails after that number of changes.
final class FakeChangeFeed implements ChangeFeed {
  /// Makes the store.
  const FakeChangeFeed(this.changes, {this.failAfter});

  /// The changes, in order.
  final List<NoteChanged> changes;

  /// The number of changes before the store fails, or `null`.
  final int? failAfter;

  @override
  Stream<Checked<NoteChanged>> after(String? afterId) async* {
    final start = afterId == null ? 0 : changes.indexWhere((change) => change.eventId == afterId) + 1;
    var count = 0;
    for (final change in changes.skip(start)) {
      if (count == failAfter) {
        yield Fail(Issues.single(const Unavailable()));
        return;
      }
      count++;
      yield Pass(change);
    }
  }
}

// #docregion test
void main() {
  MkApp<ChangeFeed> appOf(ChangeFeed feed) => MkApp(
    routes: changeRoutes,
    dependencies: feed,
    work: const UnitOfWork.none(reason: 'the changes are in memory'),
  );

  const changes = [NoteChanged('chg_1', 'Buy milk'), NoteChanged('chg_2', 'Call Bo'), NoteChanged('chg_3', 'Pay rent')];

  test('Accept: text/event-stream gives one event for each change', () async {
    final res = await appOf(
      const FakeChangeFeed(changes),
    ).send(MkRequest.get('/notes:changes').accept('text/event-stream'));
    expect(res, hasHeader('content-type', ['text/event-stream']));
    final events = res.events.valueOrNull ?? const [];
    expect(
      [for (final event in events) (event.id, event.event)],
      [
        ('chg_1', 'note'),
        ('chg_2', 'note'),
        ('chg_3', 'note'),
      ],
    );
    expect(events.first.data, {'id': 'chg_1', 'text': 'Buy milk'});
  });

  test('Last-Event-ID continues after the last event that the browser read', () async {
    final request = MkRequest.get('/notes:changes').accept('text/event-stream').header('last-event-id', 'chg_1');
    final res = await appOf(const FakeChangeFeed(changes)).send(request);
    expect([for (final event in res.events.valueOrNull ?? const <MkServerEvent>[]) event.id], ['chg_2', 'chg_3']);
  });

  test('a store that fails in the middle ends the stream with the event error', () async {
    final res = await appOf(
      const FakeChangeFeed(changes, failAfter: 1),
    ).send(MkRequest.get('/notes:changes').accept('text/event-stream'));
    final events = res.events.valueOrNull ?? const [];
    expect([for (final event in events) event.event], ['note', 'error']);
    expect(res, hasStreamProblem(code: 'cadence.unavailable', status: 503));
  });
}
// #enddocregion test
