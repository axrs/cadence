/// The optional bridge between cadence and the treble HTTP client.
///
/// Import this library with a prefix for treble, because the two packages have types with the same names:
///
/// ```dart
/// import 'package:cadence/cadence.dart';
/// import 'package:cadence_treble/cadence_treble.dart';
/// import 'package:treble/treble.dart' as treble;
/// ```
library;

export 'src/cadence_client.dart';
export 'src/checked_result.dart';
export 'src/client_issues.dart';
export 'src/client_retry.dart';
export 'src/codec_body.dart';
export 'src/converters.dart';
export 'src/deadline_timeouts.dart';
export 'src/endpoint_client.dart';
export 'src/endpoint_response.dart';
export 'src/issue_catalog.dart';
export 'src/problem_reader.dart' show pathOfPointer;
export 'src/typed_endpoint.dart';
