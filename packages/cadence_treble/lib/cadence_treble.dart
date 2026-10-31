/// The optional bridge between cadence and the treble HTTP client.
///
/// ## Call an API
///
/// - [CadenceClient]: the treble API, the codecs and the version of a client.
/// - [EndpointClient] and [TypedEndpoint]: call an `Endpoint` with its contracts.
/// - [EndpointResponse], [Answered], [NoBody], [ProblemResponse] and [UnexpectedResponse]: what a call gives.
/// - [IssueCatalog] and [ClientIssues]: read each problem back as the issue kinds of the server.
/// - [ClientRetry] and [DeadlineTimeouts]: retries and time limits.
///
/// ## Conversions
///
/// - [HeadersToTreble], [HeadersToCadence], [HttpMethodToTreble] and [HttpMethodToCadence]: the types of the two
///   packages, in both directions.
/// - [ResultToChecked] and [CheckedFromResult]: a treble result and a `Checked` value.
///
/// The test helpers are in `package:cadence_treble/testing.dart`.
///
/// Import this library with a prefix for treble, because the two packages have types with the same names:
///
/// ```dart
/// import 'package:cadence/cadence.dart';
/// import 'package:cadence_treble/cadence_treble.dart';
/// import 'package:treble/treble.dart' as treble;
/// ```
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_treble.dart';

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
export 'src/operation_wait.dart';
export 'src/problem_reader.dart' show pathOfPointer;
export 'src/typed_endpoint.dart';
