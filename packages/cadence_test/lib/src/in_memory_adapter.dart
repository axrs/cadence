/// The adapter of reference for the conformance suite. It has no transport.
library;

import 'package:cadence/cadence.dart';
import 'package:matcher/expect.dart' show fail;

import 'adapter_conformance.dart';

/// An adapter that sends each request to the app in memory, with no transport.
///
/// It does the same things that each server adapter must do:
///
/// 1. It gives each request a new id: `mem_1`, `mem_2` and so on.
/// 2. It sets the source of the request to `memory`.
/// 3. It gives the body to the app as a stream, with the length that the request declares.
///
/// It adds no response headers. The [handled] list keeps the result and the trace of each request. After it gives
/// the response, it starts the after-response work of the request in a later event, as a server does. [stop]
/// waits for this work.
///
/// ```dart
/// void main() => runAdapterConformance('InMemoryAdapter', InMemoryAdapter.new);
/// ```
///
/// Warning: Use `InMemoryAdapter` only in a test. If you call [send] before [start] or after [stop], the test
/// fails.
final class InMemoryAdapter implements AdapterUnderTest {
  App<Object?, Object?>? _app;
  var _count = 0;
  final List<Future<void>> _working = [];

  /// The result of each request that the adapter sent, in the sequence of [send].
  final List<Handled> handled = [];

  @override
  Set<String> get transportHeaders => const {};

  @override
  Future<void> start(App<Object?, Object?> app) async => _app = app;

  @override
  Future<RawResponse> send(RawRequest request) async {
    final app = _app ?? fail('Call start before send. The InMemoryAdapter has no app.');
    final body = request.body;
    final copy = RawRequest(
      method: request.method,
      uri: request.uri,
      headers: request.headers,
      body: RequestBody.stream(body.read(), contentLength: body.contentLength),
      meta: RequestMeta(
        requestId: RequestId('mem_${++_count}'),
        source: 'memory',
        deadline: request.meta.deadline,
        traceId: request.meta.traceId,
      ),
      pathParameters: request.pathParameters,
      principal: request.principal,
    );
    final result = await app.handle(copy);
    handled.add(result);
    if (result.afterResponse case final work?) _working.add(Future(work));
    return result.response;
  }

  /// Waits for the after-response work of each request that the adapter sent.
  Future<void> settle() async {
    while (_working.isNotEmpty) {
      final working = [..._working];
      _working.clear();
      await Future.wait(working);
    }
  }

  @override
  Future<void> stop() async {
    await settle();
    _app = null;
  }
}
