/// The app of the showcase. Each runtime uses this function.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:showcase_contracts/showcase_contracts.dart';

import 'node_handlers.dart';
import 'showcase_authenticator.dart';

/// The root of the showcase. It has no stores yet.
final class ShowcaseRoot {
  /// Makes the root.
  const ShowcaseRoot();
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

/// Builds the app of the showcase from the [root]. Each runtime uses this function, so each runtime gives the same
/// responses.
///
/// The [observability] is the default of the app. A test can give one with no output. This function does not
/// throw. If a check fails, it gives a `Fail` with each issue.
Checked<App<ShowcaseRoot, ShowcaseRoot>> buildShowcaseApp(
  ShowcaseRoot root, {
  Observability observability = const Observability.stdout(),
}) => App.build<ShowcaseRoot, ShowcaseRoot>(
  routes: nodeRoutes,
  root: root,
  authenticator: const ShowcaseAuthenticator<ShowcaseRoot>(),
  work: const UnitOfWork.none(reason: 'the showcase has no stores yet'),
  // Give 406 for a media type that no codec makes, so that the showcase reaches the node `accept_matches`.
  system: const SystemPolicy(strictAccept: true),
  observability: observability,
);
