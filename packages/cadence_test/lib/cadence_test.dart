/// Test tools for cadence: mocks, fakes, matchers and the conformance suites.
///
/// Use this library only in tests. The names follow a convention. `Mk*` is a mock or a test value that the test
/// controls. `Fake*` is a working copy of a store in memory.
///
/// ## The app in a test
///
/// - [MkApp]: an app in memory, with a clock, logs, metrics and jobs that the test controls.
/// - [MkRequest] and [MkResponse]: a request to send, and the response with its trace.
/// - [MkAuthenticator], [MkClock], [MkIds], [MkRateLimits] and [MkJobs]: the parts of the app that a test changes.
/// - [HandlerProbe]: one handler with no app.
///
/// ## Mocks and fakes
///
/// - [MkQueue] and [MkReply]: a recording mock of any dependency. Each call takes the next answer.
/// - [FakeUnitOfWork], [FakeIdempotencyStore], [FakeOutboxStore] and [FakeJobStore]: stores in memory.
/// - [MkLogger], [MkMetrics] and [MkTelemetry]: the logs, the metrics and the spans of a test.
///
/// ## Matchers
///
/// - [hasStatus], [hasData], [hasHeader] and [hasContract]: the parts of a response.
/// - [hasProblem], [hasIssue], [hasOnlyIssues], [isPass] and [isFail]: problems, issues and `Checked` results.
/// - [visited] and [haltedAt]: the path of a request through the decision diagram.
/// - [hasLog], [hasCounter] and [isJob]: logs, metrics and jobs.
///
/// ## Checks of an app
///
/// - [expectContractSnapshots]: a contract change that can break a client fails the test.
/// - [expectConventions], [expectIdempotent], [expectPagination] and [expectSecureDefaults]: the conventions of
///   each endpoint.
///
/// ## Conformance suites
///
/// - [runAdapterConformance]: an adapter gives the same responses as the engine.
/// - [runIdempotencyStoreConformance], [runOutboxStoreConformance], [runJobStoreConformance] and
///   [runRateLimitStoreConformance]: a store keeps the rules of its interface.
/// - [runServerConformance]: a server keeps the time limits of a connection.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_test.dart';

export 'package:glados/glados.dart' show ExploreConfig, Generator, Glados, Glados2, Glados3, Shrinkable;

export 'src/adapter_conformance.dart';
export 'src/after_response_mode.dart';
export 'src/arbitrary.dart' hide togetherGroups;
export 'src/arbitrary_invalid.dart' hide invalidInputProblems;
export 'src/codec_conformance.dart';
export 'src/compiled_bootstrap_adapter.dart';
export 'src/contract_diff.dart';
export 'src/contract_snapshots.dart';
export 'src/contract_tests.dart';
export 'src/effect_matchers.dart';
export 'src/expect_conventions.dart';
export 'src/expect_idempotent.dart';
export 'src/expect_operation.dart';
export 'src/expect_pagination.dart';
export 'src/expect_pass.dart';
export 'src/expect_redacted.dart';
export 'src/expect_rules_agree.dart';
export 'src/expect_secure_defaults.dart';
export 'src/fake_event_publisher.dart';
export 'src/fake_idempotency_store.dart';
export 'src/fake_job_store.dart';
export 'src/fake_keyset.dart';
export 'src/fake_outbox_store.dart';
export 'src/fake_runtime_api_server.dart';
export 'src/fake_unit_of_work.dart';
export 'src/filter_conformance.dart';
export 'src/for_each_version.dart';
export 'src/handler_probe.dart';
export 'src/idempotency_store_conformance.dart';
export 'src/in_memory_adapter.dart';
export 'src/issue_coverage.dart';
export 'src/issue_matchers.dart';
export 'src/job_matchers.dart';
export 'src/job_store_conformance.dart';
export 'src/keyset_conformance.dart';
export 'src/lambda_adapters.dart';
export 'src/mk_annotation.dart';
export 'src/mk_app.dart';
export 'src/mk_authenticator.dart';
export 'src/mk_clock.dart';
export 'src/mk_events.dart';
export 'src/mk_file.dart';
export 'src/mk_flags.dart';
export 'src/mk_jobs.dart';
export 'src/mk_logger.dart';
export 'src/mk_metrics.dart';
export 'src/mk_queue.dart';
export 'src/mk_rate_limits.dart' hide rateLimitHeaderProblems;
export 'src/mk_request.dart';
export 'src/mk_response.dart';
export 'src/mk_runtime_api.dart';
export 'src/mk_server_event.dart';
export 'src/mk_telemetry.dart';
export 'src/mock_server_handler.dart';
export 'src/operation_store_conformance.dart';
export 'src/outbox_store_conformance.dart';
export 'src/rate_limit_store_conformance.dart';
export 'src/response_matchers.dart';
export 'src/sample_request.dart';
export 'src/server_conformance.dart';
export 'src/server_under_test.dart' show ServerStart, ServerUnderTest;
export 'src/session_store_conformance.dart';
export 'src/trace_matchers.dart';
