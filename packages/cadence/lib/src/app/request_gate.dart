part of 'app.dart';

/// The request, the trace and the accepted media types of one request in the SYSTEM and REQUEST phases.
///
/// Each step uses it to stop the request with a problem.
final class _Gate<R, D> {
  _Gate(this.app, this.request, this.trace, {required this.accept, required this.dotted});

  /// Makes the gate of [request]. The check of the dot segments runs after the router, so that it can read the flag
  /// of the route.
  factory _Gate.of(App<R, D> app, RawRequest request, TraceRecorder trace) => _Gate(
    app,
    request,
    trace,
    accept: AcceptHeader.parse(request.header('accept')),
    dotted: !app.security.limits.allowDotSegments && hasDotSegment(request.uri.path),
  );

  final App<R, D> app;
  final RawRequest request;
  final TraceRecorder trace;
  final AcceptHeader accept;

  /// Whether the path has a dot segment that the app does not allow.
  final bool dotted;

  /// Notes [node] and [answer] in the trace, and gives the problem response of [issues].
  Handled halt(Node node, Answer answer, Issues issues, {int? status, List<String> challenges = const []}) {
    trace.visit(node, answer, issues: issues);
    return app._reject(request, trace, issues, at: node, accept: accept, status: status, challenges: challenges);
  }

  /// Refuses a path with a dot segment.
  Handled refuseDotSegments() => halt(
    .hasDotSegments,
    .yes,
    Issues.single(
      const Malformed('path'),
      source: .path,
      hint: const Because('A segment of the path has only dots, for example "..".'),
    ),
    status: 400,
  );

  /// Refuses the method of the request, with the methods in [allow].
  Handled notAllowed(Node node, Answer answer, List<String> allow) {
    if (dotted) return refuseDotSegments();
    final handled = halt(node, answer, Issues.single(MethodNotAllowed(request.method.value, allow)), status: 405);
    return handled.withHeader('allow', allow.join(', '));
  }
}
