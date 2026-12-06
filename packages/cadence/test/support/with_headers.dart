import 'package:cadence_test/cadence_test.dart';

/// Adds each header of [headers] that has a value to the [request].
MkRequest withHeaders(MkRequest request, Map<String, String?> headers) => headers.entries.fold(
  request,
  (request, header) => switch (header.value) {
    final value? => request.header(header.key, value),
    null => request,
  },
);
