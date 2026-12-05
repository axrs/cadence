part of 'local_disk_upload_store.dart';

/// `PUT /_uploads/{uploadId}`: takes the bytes of an upload for a `LocalDiskUploadStore`.
///
/// The route is for development only: `App.build` refuses it in production. The interceptor of the store answers
/// the request. The handler does not run.
const putLocalUpload = Endpoint(
  name: 'PutLocalUpload',
  method: HttpMethod.put,
  path: '/_uploads/:uploadId',
  incoming: RequestContract(name: 'IncomingLocalUpload', read: _readId),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'the store takes the bytes of an upload one time only'),
  description: 'Take the bytes of an upload, for the local disk store.',
  responses: {
    200: ResponseSpec.empty(),
    404: ResponseSpec.problem(issues: {UploadNotFound.info}),
  },
  issues: {AuthenticationInvalid.info, UnsupportedMediaType.info, Inconsistent.info, UploadNotFound.info},
);

Checked<String> _readId(RequestReader reader) {
  final id = reader.path('uploadId', const TextRule(minLength: 1, maxLength: maxUploadIdLength));
  return reader.build(() => id.value);
}

/// The handler of `PutLocalUpload`. The interceptor answers the request, so this handler does not run.
final class _Unused extends ActionHandler<String> {
  const _Unused();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.fail(const NotImplemented('PUT'));
}

/// Answers `PutLocalUpload` with the bytes of the request. Each other request goes to the next step.
final class _PutInterceptor<R> implements Interceptor<R> {
  _PutInterceptor(this._store, this._namespace);

  final LocalDiskUploadStore _store;

  final String _namespace;

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) async {
    if (exchange.endpoint.name != putLocalUpload.name) return next(exchange);
    final request = exchange.request;
    final id = exchange.pathParameters['uploadId'] ?? '';
    final Upload upload;
    switch (await _store.ticketOf(UploadId(id), request.uri)) {
      case Pass(:final value):
        upload = value;
      case Fail(:final issues):
        return _problem(issues, request.meta.requestId, _namespace);
    }
    // Read no more bytes than the ticket allows. A larger body fails with `PayloadTooLarge`.
    final Checked<void> taken = switch (await request.body.bytes(limit: upload.size)) {
      Pass(value: final bytes) => await _store.take(upload, request.headers.first('content-type'), bytes),
      Fail(:final issues) => Fail(issues),
    };
    return switch (taken) {
      Pass() => const RawResponse(status: 200, headers: Headers.empty(), body: .empty),
      Fail(:final issues) => _problem(issues, request.meta.requestId, _namespace),
    };
  }

  static RawResponse _problem(Issues issues, String requestId, String namespace) {
    final status = issues.any((issue) => issue.kind is UploadNotFound) ? 404 : issues.status;
    return RawResponse(
      status: status,
      headers: Headers.of({'x-request-id': requestId}),
      body: EncodedBody.bytes(
        utf8.encode(jsonEncode(Problem.toData(issues, status: status, requestId: requestId, namespace: namespace))),
        contentType: 'application/problem+json',
      ),
    );
  }
}
