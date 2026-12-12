part of 'app.dart';

/// Completes [done] with the response of [make], if [done] is not complete.
void _complete(Completer<Handled> done, Handled Function() make) {
  if (!done.isCompleted) done.complete(make());
}

/// The settings of an [App], except its routes. `App.build` makes them one time. A copy of the app with other
/// routes keeps the same settings.
final class _AppParts<R, D> {
  _AppParts({
    required this.root,
    required this.work,
    required this.workDefaults,
    required this.commitWhen,
    required this.unboundDeps,
    required this.effectRegistry,
    required this.jobRegistry,
    required this.jobStore,
    required this.effectDeps,
    required this.authenticator,
    required this.codecs,
    required this.system,
    required this.versions,
    required this.idempotencyPolicy,
    required this.idempotency,
    required this.outbox,
    required this.security,
    required this.contracts,
    required this.warnings,
    required this.encoder,
    required this.observability,
    required this.interceptors,
    required Languages languages,
    required this.paging,
    required this.rateLimits,
    required this.rateStore,
    required this.clock,
    required this.namespace,
    required this.flags,
    required this.operationsBuilder,
    required this.maxEffects,
    required this.connections,
  }) : messages = languages.messages,
       languages = Map.unmodifiable(languages.others),
       defaultLanguage = languages.defaultLanguage;

  final R root;
  final UnitOfWork<R, D>? work;
  final WorkOptions workDefaults;
  final CommitWhen commitWhen;
  final D Function(R root)? unboundDeps;
  final EffectRegistry<D> effectRegistry;
  final JobRegistry<D> jobRegistry;
  final JobStore Function(D deps)? jobStore;
  final D Function(R root)? effectDeps;
  final Authenticator<D> authenticator;
  final CodecRegistry codecs;
  final SystemPolicy system;
  final VersionPolicy versions;
  final IdempotencyPolicy idempotencyPolicy;
  final IdempotencyStore Function(D deps)? idempotency;
  final OutboxStore Function(D deps)? outbox;
  final SecurityPolicy security;
  final ContractPolicy contracts;
  final List<Issue> warnings;
  final ReplyEncoder encoder;
  final Observability observability;
  final List<Interceptor<R>> interceptors;
  final IssueMessages messages;
  final Map<String, IssueMessages> languages;
  final String defaultLanguage;
  final PagingPolicy paging;
  final RateLimits rateLimits;
  final RateLimitStore rateStore;
  final Clock clock;
  final String namespace;
  final FlagSource? flags;
  final OperationStore Function(D deps)? operationsBuilder;
  final int maxEffects;
  final ConnectionStore? connections;
}
