part of 'dev_tool_routes.dart';

Reply _json(Object? data) {
  final bytes = utf8.encode(jsonEncode(data));
  return Reply.ok(
    Rendered({.json: () => Pass(EncodedBody.bytes(bytes, contentType: 'application/json'))}),
  );
}

/// Gives the summaries of the newest kept traces.
final class _RequestsHandler extends ActionHandler<Object?> {
  const _RequestsHandler(this.traces);

  final TraceStore traces;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => switch (await traces.recent(
    limit: incoming! as int,
  )) {
    Pass(value: final kept) => _json({
      'requests': [
        for (final trace in kept)
          {
            for (final key in _summaryKeys) key: ?trace.data[key],
          },
      ],
    }),
    Fail(:final issues) => Reply.reject(issues),
  };
}

/// Gives one kept trace, or `404`.
final class _TraceHandler extends ResourceHandler<Object?, StoredTrace> {
  const _TraceHandler(this.traces);

  final TraceStore traces;

  @override
  Future<Lookup<StoredTrace>> load(Object? incoming, RequestContext ctx) async =>
      switch (await traces.find(incoming! as String)) {
        Pass(value: final trace?) => Lookup.found(trace),
        Pass() => const Lookup.missing(),
        Fail(:final issues) => Lookup.failed(issues),
      };

  @override
  Future<Reply> handleFound(Object? incoming, StoredTrace resource, RequestContext ctx) async => _json(resource.data);
}

/// Runs one attempt of a scheduled job now.
final class _RunHandler extends ActionHandler<Object?> {
  const _RunHandler(this.activity);

  final DevActivity activity;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async =>
      switch (await activity.runNow(incoming! as String)) {
        Pass(:final value) => _json(value),
        Fail(:final issues) => Reply.reject(issues),
      };
}

/// Gives the result of a dry run of the request in the body.
final class _ExplainHandler extends ActionHandler<Object?> {
  const _ExplainHandler(this.explain, this.redaction);

  final Future<Handled> Function(RawRequest request) explain;
  final Redaction redaction;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    final explained = incoming! as _Explained;
    final target = explained.target.startsWith('/') ? explained.target : '/${explained.target}';
    var headers = const Headers.empty();
    for (final (name, value) in explained.headers) {
      headers = headers.add(name, value);
    }
    final body = explained.body;
    final handled = await explain(
      RawRequest(
        method: HttpMethod(explained.method.toUpperCase()),
        uri: Uri.parse('http://localhost$target'),
        headers: headers,
        body: body == null ? RequestBody.empty() : RequestBody.bytes(utf8.encode(body)),
        meta: RequestMeta(requestId: RequestId('explain_${ctx.requestId}'), source: 'explain'),
      ),
    );
    return switch (StoredTrace.of(handled.trace, redaction: redaction)) {
      Pass(:final value) => _json({'status': handled.response.status, 'trace': value.data}),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}

/// Gives the Data that [data] makes for the request.
final class _DataHandler extends ActionHandler<Object?> {
  const _DataHandler(this.data);

  final Object? Function(RequestContext ctx) data;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => _json(data(ctx));
}

/// Accepts a request only from this computer, and not from a page of another site.
///
/// The dev tools need no credential. A page of another site can send a request to `localhost`, and a host name that
/// the page controls can point to `127.0.0.1` (DNS rebinding). Thus the guard refuses a request with `403` if one of
/// these is true:
///
/// 1. The adapter knows the client address, and it is not a loopback address.
/// 2. The `Host` header is not `localhost`, `127.0.0.1` or `[::1]`, with or without a port.
/// 3. The `Origin` header is there, and it is not the origin of the `Host` header.
/// 4. The `Sec-Fetch-Site` header is `cross-site`.
///
/// A client on the network can send `Host: localhost`, so the guard also examines the client address. A request with
/// no `Host` header passes, for example a request in a test. A browser always sends the header. In a container, a
/// client on the host computer has the address of the bridge, not a loopback address, so the guard refuses it.
final class _LocalOnly<D> implements Authenticator<D> {
  const _LocalOnly();

  static const _hosts = {'localhost', '127.0.0.1', '[::1]'};

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async {
    if (request.meta.clientIp case final ip? when !_isLoopback(ip)) return _refused('not_local');
    final headers = request.headers;
    final host = headers.first('host')?.trim().toLowerCase();
    if (host != null && !_hosts.contains(_withoutPort(host))) return _refused('not_local');
    final origin = headers.first('origin')?.trim().toLowerCase();
    if (origin != null && (host == null || origin != 'http://$host' && origin != 'https://$host')) {
      return _refused('cross_origin');
    }
    if (headers.first('sec-fetch-site')?.trim().toLowerCase() == 'cross-site') return _refused('cross_site');
    return const Anonymous();
  }

  /// Whether [ip] is a loopback address: `127.0.0.0/8`, `::1`, or `127.0.0.0/8` mapped to IPv6.
  static bool _isLoopback(String ip) {
    final address = ip.trim().toLowerCase();
    if (address == '::1' || address == '0:0:0:0:0:0:0:1') return true;
    final v4 = address.startsWith('::ffff:') ? address.substring(7) : address;
    final parts = v4.split('.');
    return parts.length == 4 && parts.first == '127' && parts.every((part) => int.tryParse(part) != null);
  }

  /// Gives the [host] with no port, for example `localhost` for `localhost:8080`, and `[::1]` for `[::1]:8080`.
  static String _withoutPort(String host) {
    if (host.startsWith('[')) {
      final end = host.indexOf(']');
      return end < 0 ? host : host.substring(0, end + 1);
    }
    final colon = host.indexOf(':');
    return colon < 0 ? host : host.substring(0, colon);
  }

  static Refused _refused(String reason) => .new(Issues.single(Forbidden(reason: reason)));

  @override
  String toString() => '_LocalOnly';
}
