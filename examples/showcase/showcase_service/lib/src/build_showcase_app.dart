/// The app of the showcase. Each runtime uses this function.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:showcase_contracts/showcase_contracts.dart';

import 'convention_handlers.dart';
import 'format_handlers.dart';
import 'node_handlers.dart';
import 'showcase_authenticator.dart';

/// The root of the showcase: the stores, in memory.
///
/// The showcase has no database. It uses the stores in memory of `cadence_test`, which follow the rules of the real
/// stores. A real app uses a store of `cadence_sql` or `cadence_aws`.
final class ShowcaseRoot {
  /// Makes the root with empty stores.
  ShowcaseRoot() : idempotency = FakeIdempotencyStore();

  /// The store of the idempotency keys.
  final IdempotencyStore idempotency;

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
];

/// The unit of work of the showcase. The stores are in memory, so a transaction has nothing to commit or roll back.
///
/// A real app uses the transactions of its database, for example `SqlUnitOfWork` of `cadence_sql`.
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
  scheme: VersionScheme.major,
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
  routes: [...nodeRoutes, ...formatRoutes, ...conventionRoutes],
  idempotency: (root) => root.idempotency,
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
);
