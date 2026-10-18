/// The samples of the page about the request flow.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'architecture.dart';

// #docregion path
/// Gives the nodes that the engine visited for one request, each with its answer, for example `route_matched: yes`.
Future<List<String>> pathOf(App<NotesDeps, NotesDeps> app, RawRequest request) async {
  final handled = await app.handle(request);
  return [
    for (final step in handled.trace.steps)
      if (step case NodeVisited(:final node, :final answer)) '${node.wireName}: ${answer.name}',
  ];
}
// #enddocregion path

// #docregion interceptor
/// Adds the header `Server-Timing` with the time of the rest of the request.
///
/// The interceptor calls `next` one time. It does not throw.
final class TimingInterceptor<R> implements Interceptor<R> {
  /// Makes the interceptor.
  const TimingInterceptor();

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) async {
    final clock = Stopwatch()..start();
    final response = await next(exchange);
    return RawResponse(
      status: response.status,
      headers: response.headers.set('server-timing', 'app;dur=${clock.elapsedMilliseconds}'),
      body: response.body,
    );
  }
}

/// Builds the app of the notes with the [TimingInterceptor]. The first interceptor of the list is the outer one.
Checked<App<NotesDeps, NotesDeps>> buildTimedNotesApp(NotesDeps root) => App.build<NotesDeps, NotesDeps>(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  interceptors: const [TimingInterceptor()],
);
// #enddocregion interceptor
