/// The app of the showcase. Each runtime uses this function.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:cadence_uploads/testing.dart';
import 'package:showcase_contracts/showcase_contracts.dart';

import 'convention_handlers.dart';
import 'format_handlers.dart';
import 'node_handlers.dart';
import 'pipeline_handlers.dart';
import 'showcase_authenticator.dart';
import 'socket_handlers.dart';

/// The root of the showcase: the stores, in memory.
///
/// The showcase has no database. It uses the stores in memory of `cadence_test`, which follow the rules of the real
/// stores. A real app uses a store of `cadence_sql` or `cadence_aws`.
final class ShowcaseRoot {
  /// Makes the root with empty stores. The [clock] gives the age of the snapshot of the flags.
  ShowcaseRoot({Clock clock = const Clock.system()})
    : idempotency = FakeIdempotencyStore(),
      outbox = FakeOutboxStore(),
      jobs = FakeJobStore(),
      uploads = FakeUploadStore(),
      flagService = ShowcaseFlagService() {
    flags = RefreshedFlags(flagService, every: ShowcaseFlagService.period, clock: clock);
  }

  /// The remote service of the feature flags. A test changes its values, or makes it fail.
  final ShowcaseFlagService flagService;

  /// The flags of the app: the last snapshot of [flagService], refreshed in the background.
  late final RefreshedFlags flags;

  /// The store of the idempotency keys.
  final IdempotencyStore idempotency;

  /// The outbox. The engine adds each outbox effect in the transaction of the request.
  final FakeOutboxStore outbox;

  /// The queue of the jobs.
  final FakeJobStore jobs;

  /// The store of the uploads. The upload URLs of its tickets go to `https://uploads.mk.test`.
  final FakeUploadStore uploads;

  /// The open chat sockets.
  final InMemoryConnectionStore connections = InMemoryConnectionStore();

  /// The sockets of this process. The server attaches each upgraded socket.
  final LocalSockets sockets = LocalSockets();

  /// The title of each delivered `NoteSaved` event, in sequence.
  final List<String> events = [];

  /// The result of each run of the job `CountLetters`.
  final List<String> letterCounts = [];

  /// The title of each order, in sequence.
  final List<String> orders = [];
}

/// The routes of the terminal nodes of the decision diagram.
final nodeRoutes = <Route<Object?, ShowcaseRoot>>[
  Route.of(getOk, (_) => okHandler()),
  Route.of(postCreated, (_) => createdHandler()),
  Route.of(deleteNoContent, (_) => noContentHandler()),
  Route.of(postAccepted, (_) => acceptedHandler()),
  Route.of(postSeeOther, (_) => seeOtherHandler()),
  Route.of(getMultipleChoices, (_) => multipleChoicesHandler()),
  Route.of(getResource, (_) => const ResourceNodeHandler()),
  Route.of(putResource, (_) => const ResourceNodeHandler()),
  Route.of(getSignedIn, (_) => const SignedInHandler()),
  Route.of(postBody, (_) => const BodyHandler()),
  Route.of(getForbidden, (_) => const ForbiddenHandler()),
  Route.of(getPaymentRequired, (_) => const PaymentRequiredHandler()),
  Route.of(postConflict, (_) => conflictHandler()),
  Route.of(getFailure, (_) => const FailureHandler()),
  Route.of(getTimeout, (_) => const SlowHandler()),
  const Route<String, ShowcaseRoot>.handle(getForward, forward, allowDotSegments: true),
];

/// The routes of the formats.
final formatRoutes = <Route<Object?, ShowcaseRoot>>[
  Route.of(getVersionV1, (_) => const MessageHandler('version 1')),
  Route.of(getVersion, (_) => const MessageHandler('version 2')),
  Route.of(getCodecs, (_) => const MessageHandler('the same message in each format')),
  Route.of(getCompressed, (_) => MessageHandler(largeMessage)),
];

/// The routes of the conventions.
final conventionRoutes = <Route<Object?, ShowcaseRoot>>[
  Route.of(postOrder, (root) => OrderHandler(root.orders)),
  Route.of(listColours, (_) => const ColourHandler()),
  Route.of(getLimited, (_) => const MessageHandler('not limited yet')),
  Route.of(ShowcaseFlags.getBeta, (_) => const MessageHandler('the beta is on')),
  Route.of(ShowcaseFlags.getGreeting, (_) => const GreetingHandler()),
];

/// The remote service of the feature flags of the showcase.
///
/// A real app reads its flags from a service, for example with an HTTP client. This service keeps them in memory.
/// It is a `FlagSource`, so `RefreshedFlags` can read it in the background.
final class ShowcaseFlagService implements FlagSource {
  /// The period of the refresh of the flags.
  static const period = Duration(seconds: 30);

  final Map<String, Object?> _values = {};

  /// Whether the service is not available. Then each read gives a `Fail`.
  bool down = false;

  /// Gives the flag [name] the [value].
  void set(String name, Object? value) => _values[name] = value;

  @override
  Future<Checked<FlagSnapshot>> read() =>
      down ? .value(Fail(Issues.single(const Unavailable()))) : FlagSource.fixed({..._values}).read();

  @override
  String toString() => 'ShowcaseFlagService';
}

/// The job `CountLetters` of the showcase.
final countLettersJob = countLetters<ShowcaseRoot>((root) => root.letterCounts);

/// The upload routes, with one purpose: an image of a note, 5 MB or less.
final showcaseUploads = Uploads<ShowcaseRoot>(
  store: (root) => root.uploads,
  purposes: const UploadPurposes({
    'note-image': UploadPurpose(types: {'image/png', 'image/jpeg'}, maxBytes: 5 << 20),
  }),
);

/// The routes of the streams, the effects, the jobs and the uploads.
final pipelineRoutes = <Route<Object?, ShowcaseRoot>>[
  Route.of(getStream, (_) => const StreamHandler()),
  Route.of(postEvent, (_) => const EventHandler()),
  Route.of(getEvents, (root) => ReportHandler(() => 'delivered: ${root.events.join(', ')}')),
  Route.of(postJob, (_) => JobEnqueueHandler<ShowcaseRoot>(countLettersJob)),
  Route.of(getJobs, (root) => ReportHandler(() => 'queued: ${root.jobs.queued.length}')),
  ...showcaseUploads.routes,
];

/// The chat socket. The servers of shelf, cadence and relic serve it; dart_frog and Lambda do not.
final socketRoutes = <Route<Object?, ShowcaseRoot>>[Route.of(openChat, (_) => const ChatHandler())];

/// Each route of the showcase. Mode A of dart_frog gives each file route its part of this list.
final showcaseRoutes = [...nodeRoutes, ...formatRoutes, ...conventionRoutes, ...pipelineRoutes, ...socketRoutes];

/// How the engine delivers each effect. `NoteSaved` goes through the outbox, and the engine delivers it after the
/// response.
final showcaseEffects = EffectRegistry<ShowcaseRoot>([
  EffectRoute.outbox<NoteSaved, ShowcaseRoot>(
    NoteSaved.contract,
    handle: (event, ctx, root) async {
      root.events.add(event.title);
      return Checked.ok;
    },
    eager: true,
  ),
]);

/// The unit of work of the showcase. The stores are in memory, so a transaction has nothing to commit or roll back.
///
/// A real app uses the transactions of its database, for example `PgUnitOfWork` of `cadence_sql`.
final showcaseWork = TransactionUnitOfWork<ShowcaseRoot, ShowcaseRoot, Object?>(
  begin: (root, options) async => const Pass(null),
  bind: (root, transaction, work) => root,
  commit: (transaction) async => Checked.ok,
  rollback: (transaction) async => Checked.ok,
  unbound: (root) => root,
);

/// The key that signs the cursors of the pages. A real app reads its keys from a secret store.
const showcaseCursorKey = 'the-showcase-key-of-thirty-two-bytes';

/// The API versions of the showcase. A request without a version gets version 1.
final showcaseVersions = VersionPolicy(
  scheme: .major,
  versions: [
    VersionInfo(v1, released: DateTime.utc(2026)),
    VersionInfo(v2, released: DateTime.utc(2026, 6)),
  ],
);

/// The origin that can call the showcase from a browser.
const showcaseCors = Cors.allow(origins: {'https://app.example'});

/// Builds the app of the showcase from the [root]. Each runtime uses this function, so each runtime gives the same
/// responses.
///
/// The [observability] is the default of the app. A test can give one with no output. This function does not
/// throw. If a check fails, it gives a `Fail` with each issue.
Checked<App<ShowcaseRoot, ShowcaseRoot>> buildShowcaseApp(
  ShowcaseRoot root, {
  Observability observability = const Observability.stdout(),
}) => App.build<ShowcaseRoot, ShowcaseRoot>(
  routes: showcaseRoutes,
  effects: EffectHandling(registry: showcaseEffects, outbox: (root) => root.outbox),
  jobs: Jobs(registry: JobRegistry([countLettersJob]), store: (root) => root.jobs),
  idempotency: IdempotencyKeys(store: (root) => root.idempotency),
  paging: const PagingPolicy(keys: [showcaseCursorKey]),
  rateLimits: const RateLimits(),
  codecs: CodecRegistry([const JsonCodec(), const CborCodec()], fallback: const JsonCodec()),
  versions: showcaseVersions,
  security: const SecurityPolicy.strict(cors: showcaseCors),
  interceptors: [
    CompressionInterceptor<ShowcaseRoot>([Compressor('gzip', gzip.encode)]),
  ],
  root: root,
  authenticator: const ShowcaseAuthenticator<ShowcaseRoot>(),
  work: showcaseWork,
  // Give 406 for a media type that no codec makes, so that the showcase reaches the node `accept_matches`.
  system: const SystemPolicy(strictAccept: true),
  observability: observability,
  flags: root.flags,
  sockets: Sockets(store: root.connections, sender: root.sockets),
);
