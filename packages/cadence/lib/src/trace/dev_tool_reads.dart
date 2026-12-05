part of 'dev_tool_routes.dart';

/// The largest number of traces that `?limit=` can ask for.
const _maxLimit = 1000;

/// The number of traces with no `?limit=`.
const _defaultLimit = 50;

/// The maximum length of a request id or of a name.
const _maxNameLength = 200;

/// The maximum length of a value or a target in a body of the dev tools.
const _maxTextLength = 8000;

/// The maximum length of a body that the dev tools send again.
const _maxBodyLength = 1000000;

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

Checked<Object?> _readLimit(RequestReader r) {
  final limit = r.queryOr('limit', const Integer(min: 1, max: _maxLimit), _defaultLimit);
  return r.build(() => limit.value);
}

Checked<Object?> _readRequestId(RequestReader r) {
  final requestId = r.path('requestId', const TextRule(minLength: 1, maxLength: _maxNameLength));
  return r.build(() => requestId.value);
}

Checked<Object?> _readName(RequestReader r) {
  final name = r.path('name', const TextRule(minLength: 1, maxLength: _maxNameLength));
  return r.build(() => name.value);
}

/// A request that the explain route runs as a dry run.
final class _Explained {
  const _Explained({required this.method, required this.target, required this.headers, required this.body});

  final String method;
  final String target;
  final List<(String, String)> headers;
  final String? body;
}

Checked<(String, String)> _readHeader(ObjectReader f) {
  final name = f.required('name', const TextRule(minLength: 1, maxLength: _maxNameLength));
  final value = f.required('value', const TextRule(maxLength: _maxTextLength));
  return f.build(() => (name.value, value.value));
}

Checked<_Explained> _readExplained(ObjectReader f) {
  final method = f.required('method', const TextRule(minLength: 1, maxLength: 20));
  final target = f.required('target', const TextRule(minLength: 1, maxLength: _maxTextLength));
  final headers = f.withDefault(
    'headers',
    const Many(ObjectRule(_readHeader), maxItems: 100),
    const <(String, String)>[],
  );
  final body = f.optional('body', const TextRule(maxLength: _maxBodyLength));
  return f.build(
    () => _Explained(method: method.value, target: target.value, headers: headers.value, body: body.value),
  );
}

Checked<Object?> _readExplain(RequestReader r) {
  final body = r.body(const ObjectRule(_readExplained));
  return r.build(() => body.value);
}
