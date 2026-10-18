/// The handlers of the streams, the effects and the jobs.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:showcase_contracts/showcase_contracts.dart';

import 'convention_handlers.dart';

Object? _same(String value) => value;

/// The input of the job `CountLetters`: a title.
const _title = Contract<String>(name: 'IncomingCountLetters', schema: TextRule(minLength: 1), toData: _same);

/// Counts the letters of a title, and keeps the result in [counts].
final class CountLettersHandler extends JobHandler<String> {
  /// Makes the handler that adds each result to [counts].
  const CountLettersHandler(this.counts);

  /// The result of each run: the title and its number of letters.
  final List<String> counts;

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    counts.add('$job: ${job.length}');
    return const Pass(JobOutcome.done());
  }
}

/// The job `CountLetters`. The function [countsOf] gives the list of results of the dependencies.
Job<String, D> countLetters<D>(List<String> Function(D dependencies) countsOf) => Job<String, D>(
  name: 'CountLetters',
  incoming: _title,
  create: (deps) => CountLettersHandler(countsOf(deps)),
);

/// The handler of `GET /pipeline/stream`.
final class StreamHandler extends ActionHandler<void> {
  /// Makes the handler.
  const StreamHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.ok(StreamedPayload.values(colourContract, Stream.fromIterable(colours)));
}

/// The handler of `POST /pipeline/events`. It records the event, and does not deliver it.
final class EventHandler extends ActionHandler<IncomingNote> {
  /// Makes the handler.
  const EventHandler();

  @override
  Future<Reply> handle(IncomingNote incoming, RequestContext ctx) async {
    ctx.effects.record(NoteSaved(incoming.title));
    return Reply.accepted();
  }
}

/// The handler of `POST /pipeline/jobs`. It records the job, and the engine enqueues it after the commit.
final class JobEnqueueHandler<D> extends ActionHandler<IncomingNote> {
  /// Makes the handler of the [job].
  const JobEnqueueHandler(this.job);

  /// The job to enqueue.
  final Job<String, D> job;

  @override
  Future<Reply> handle(IncomingNote incoming, RequestContext ctx) async {
    ctx.effects.enqueue(job, incoming.title);
    return Reply.accepted();
  }
}

/// A handler that gives `200` with the text of [message] at the time of the request.
final class ReportHandler extends ActionHandler<void> {
  /// Makes the handler.
  const ReportHandler(this.message);

  /// Makes the text.
  final String Function() message;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.ok(OutgoingMessage.contract.of(OutgoingMessage(message())));
}
