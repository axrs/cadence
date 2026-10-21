/// The samples of the guide to traces, sampling and the explorer.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';

// #docregion policy
/// Keeps each failure of the server, each request of a support engineer, each slow request, a tenth of the client
/// errors, and nothing else.
TracePolicy tracePolicyOf(TraceStore store, {required List<String> debugKeys, Clock clock = const Clock.system()}) =>
    TracePolicy(
      store: store,
      keep: TraceSampling.rules([
        KeepWhen.status(atLeast: 500),
        KeepWhen.terminalNode('safety_net'),
        KeepWhen.debugHeader(keys: debugKeys, clock: clock),
        KeepWhen.slowerThan(const Duration(seconds: 2)),
        KeepWhen.status(atLeast: 400, rate: 0.1),
      ]),
    );
// #enddocregion policy

// #docregion server
/// The traces of a server with no cloud store: files in the directory that the operator chooses. The store keeps
/// the latest 10 000 traces.
TracePolicy serverTraces(Map<String, String> environment) => tracePolicyOf(
  FileTraceStore(environment['NOTES_TRACE_DIR'] ?? '.cadence/traces'),
  debugKeys: [?environment['NOTES_DEBUG_KEY']],
);
// #enddocregion server
