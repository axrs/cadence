/// The id of a request.
library;

/// The id of one request, for example from the `X-Request-Id` header. The logs, the trace and the effects of the
/// request carry it.
///
/// The type is a view of the text, so each read of a `String` also works. A `RequestId` and the id of another kind
/// of record are different types, so a call cannot mix them.
extension type const RequestId(String value) implements String {}
