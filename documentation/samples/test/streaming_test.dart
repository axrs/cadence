import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/guides/streaming.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A feed of the [notes]. If [failAfter] is not `null`, the feed fails after that number of notes.
final class FakeNoteFeed implements NoteFeed {
  FakeNoteFeed(this.notes, {this.failAfter});

  final List<Note> notes;
  final int? failAfter;

  @override
  Stream<Checked<Note>> all() async* {
    for (final (index, note) in notes.indexed) {
      if (index == failAfter) {
        yield Fail(Issues.single(const Unavailable()));
        return;
      }
      yield Pass(note);
    }
  }
}

// #docregion test
void main() {
  MkApp<NoteFeed> appOf(NoteFeed feed) => MkApp(
    routes: streamRoutes,
    dependencies: feed,
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
  );

  const notes = [Note('Buy milk'), Note('Call Bo'), Note('Pay rent')];

  test('the default is NDJSON: one JSON value for each line', () async {
    final res = await appOf(FakeNoteFeed(notes)).send(MkRequest.get('/notes:export'));
    expect(res.items(Note.contract).valueOrNull?.map((note) => note.text), ['Buy milk', 'Call Bo', 'Pay rent']);
  });

  test('Accept: text/csv gives a header row and one row for each note', () async {
    final res = await appOf(FakeNoteFeed(notes)).send(MkRequest.get('/notes:export').accept('text/csv'));
    expect(utf8.decode(res.bytes), 'text\r\nBuy milk\r\nCall Bo\r\nPay rent\r\n');
  });

  test('a store that fails in the middle ends the stream with a problem item', () async {
    final res = await appOf(FakeNoteFeed(notes, failAfter: 2)).send(MkRequest.get('/notes:export'));
    expect(res, hasStatus(200));
    expect(res, hasStreamProblem(code: 'cadence.unavailable', status: 503));
  });
}
// #enddocregion test
