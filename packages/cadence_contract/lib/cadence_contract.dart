/// The shared part of cadence: data, schemas, issues, contracts and endpoints. Server and client code can use it.
///
/// This library imports no `dart:io`, no `dart:html` and no `shelf`. A Flutter app can use it.
///
/// ## Results and issues
///
/// - [Checked], [Pass] and [Fail]: the result of each operation that can fail. A public API does not throw.
/// - [Issue] and [Issues]: one problem, and a list of problems. Each issue has a code, a pointer and params.
/// - [IssueKind], [IssueInfo] and [DomainIssue]: the kinds of the issues. [NotFound], [Conflict] and [Required]
///   are examples. [Problem] is the problem JSON of RFC 9457.
///
/// ## Data and schemas
///
/// - [Data], [DataTimestamp], [DataBytes] and [Date]: the values that a codec reads and writes.
/// - [Schema]: a rule that parses data and describes itself. Each rule is `const`.
/// - [ObjectRule] with [ObjectReader]: an object, with each issue of each field.
/// - [TextRule], [Integer], [Number], [Choice], [Many], [MapOf], [Union], [Timestamp], [Email] and [Uuid]: the
///   rules of the values.
/// - [Described], [DeprecatedField], [PersonalField] and [SensitiveField]: a rule with more information.
///
/// ## Contracts and endpoints
///
/// - [Contract]: the rule and the encoder of a value that the server sends.
/// - [RequestContract] with [RequestReader]: reads the path, the query, the headers and the body of a request.
/// - [Endpoint] and [ResponseSpec]: a method, a path, the contracts and the possible responses.
/// - [Authentication], [Idempotency], [RateLimit], [CachePolicy] and [Preconditions]: what the endpoint declares.
/// - [Paging], [PageRequest], [Cursor] and [OutgoingPage]: lists, one page at a time.
/// - [ApiVersion] and [Versions]: the versions of an API.
/// - [IncomingRequest], [IncomingBody] and [OutgoingContract]: the annotations of `cadence_contract_gen`.
///
/// The `documentation` folder of the cadence repository has the concepts and the guides.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_contract.dart';

export 'src/access.dart';
export 'src/annotations.dart';
export 'src/api_version.dart';
export 'src/cache_policy.dart';
export 'src/checked.dart';
export 'src/config/config_contract.dart';
export 'src/contract.dart';
export 'src/data.dart';
export 'src/data_path.dart';
export 'src/data_values.dart';
export 'src/date.dart';
export 'src/endpoint.dart';
export 'src/feature_flag.dart';
export 'src/field_selection.dart';
export 'src/http_method.dart';
export 'src/idempotency.dart';
export 'src/issue.dart';
export 'src/issue_kind.dart';
export 'src/issue_messages.dart';
export 'src/issue_path.dart';
export 'src/issues.dart';
export 'src/message_key.dart';
export 'src/operation_endpoints.dart';
export 'src/operation_status.dart';
export 'src/outgoing_page.dart';
export 'src/patch.dart';
export 'src/problem.dart';
export 'src/rate_limit.dart';
export 'src/request/filters.dart' hide isFilterKey, readFilters;
export 'src/request/paging.dart';
export 'src/request/request_contract.dart';
export 'src/request/request_parts.dart';
export 'src/request/request_text.dart';
export 'src/rules/choice.dart';
export 'src/rules/deprecated_field.dart';
export 'src/rules/described.dart';
export 'src/rules/file_upload.dart';
export 'src/rules/many.dart';
export 'src/rules/map_of.dart';
export 'src/rules/media_sniffing.dart';
export 'src/rules/number_rules.dart';
export 'src/rules/object_rule.dart';
export 'src/rules/personal_field.dart';
export 'src/rules/sensitive_field.dart';
export 'src/rules/text_rule.dart';
export 'src/rules/union.dart';
export 'src/rules/value_rules.dart';
export 'src/rules/wrapped_rules.dart';
export 'src/sampler.dart';
export 'src/schema.dart';
export 'src/schema_constraints.dart';
export 'src/seeded_hash.dart';
export 'src/socket_messages.dart';
export 'src/sse_event.dart';
export 'src/timeouts.dart';
export 'src/value_equality.dart';
