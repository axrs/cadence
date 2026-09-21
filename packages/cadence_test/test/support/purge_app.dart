/// A route that records an effect, and the registry that delivers it to a log.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// An effect: the purge of a path from a cache.
final class Purged {
  const Purged(this.path);
  final String path;
}

/// Records `Purged` for the path parameter, and gives a 204.
final class PurgeHandler extends ActionHandler<String> {
  PurgeHandler(this.log);
  final List<String> log;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    log.add('handle $incoming');
    ctx.effects.record(Purged(incoming));
    return const Reply.noContent();
  }
}

Checked<String> readPath(RequestReader r) {
  final path = r.path('path', const TextRule());
  return r.build(() => path());
}

/// `GET /purge/:path`. The dependencies are the log.
const purgeRoute = Route<Object?, List<String>>.of(
  Endpoint<String>(
    name: 'Purge',
    method: HttpMethod.get,
    path: '/purge/:path',
    incoming: RequestContract<String>(name: 'IncomingPurge', read: readPath),
    authentication: Authentication.none,
    responses: {204: ResponseSpec.empty()},
  ),
  PurgeHandler.new,
);

/// Adds `purge <path>` to the log for each `Purged` effect.
final purgeEffects = EffectRegistry<List<String>>([
  EffectRoute.afterCommit<Purged, List<String>>(
    handle: (effect, ctx, log) async {
      log.add('purge ${effect.path}');
      return Checked.ok;
    },
  ),
]);
