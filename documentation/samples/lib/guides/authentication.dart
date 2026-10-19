/// The samples of the guide to authentication and identities.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A member of the club: the user of the app.
final class Member {
  /// Makes the member [name] with the [plan].
  const Member(this.name, this.plan);

  /// The name.
  final String name;

  /// The plan, for example `gold`.
  final String plan;

  /// The contract of the response.
  static const contract = Contract<Member>(name: 'Member', schema: ObjectRule(_read), toData: _toData);

  static Checked<Member> _read(ObjectReader f) {
    final name = f.required('name', const TextRule());
    final plan = f.required('plan', const TextRule());
    return f.build(() => Member(name(), plan()));
  }

  static Object? _toData(Member member) => {'name': member.name, 'plan': member.plan};
}

/// The dependencies: the members, by the subject of their tokens.
typedef ClubDeps = ({Map<String, Member> members});

// #docregion endpoint
/// `GET /me`: gives the member of the caller.
///
/// The caller must have a token with the scope `profile:read`.
const getMe = Endpoint<void>(
  name: 'GetMe',
  method: HttpMethod.get,
  path: '/me',
  incoming: RequestContract<void>(name: 'IncomingGetMe', read: _readNothing),
  authentication: Authentication.required,
  access: Access(scopes: {'profile:read'}),
  responses: {200: ResponseSpec.of(Member.contract)},
);
// #enddocregion endpoint

/// Reads a request that has no parameters and no body.
Checked<void> _readNothing(RequestReader r) => r.build(() {});

// #docregion handler
/// Gives the member of the caller. The authenticator found the member, so the handler only reads it.
final class GetMeHandler extends ActionHandler<void> {
  /// Makes the handler.
  const GetMeHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(ctx.userAs<Member>(), (member) => Reply.ok(Member.contract.of(member)));
}
// #enddocregion handler

// #docregion resolve
/// Finds the member of the [subject] of a token. A subject with no member gets `403`.
Future<Checked<Object?>> resolveMember(ClubDeps deps, String subject) async => Pass(deps.members[subject]);
// #enddocregion resolve

/// The routes of the app.
const clubRoutes = <Route<Object?, ClubDeps>>[Route<void, ClubDeps>.of(getMe, _getMe)];

GetMeHandler _getMe(ClubDeps deps) => const GetMeHandler();

/// Builds the app with the authenticator [auth].
Checked<App<ClubDeps, ClubDeps>> buildClubApp(ClubDeps root, {Authenticator<ClubDeps>? auth}) =>
    App.build<ClubDeps, ClubDeps>(
      routes: clubRoutes,
      root: root,
      work: const UnitOfWork.none(reason: 'the members are in memory'),
      authenticator: auth,
    );

// #docregion production
/// Makes the authenticator of the server for the OpenID Connect [issuer].
///
/// Call it in the root function, before `App.build`. If the discovery fails, the result is a `Fail`, and the
/// server does not start.
Future<Checked<Authenticator<ClubDeps>>> serverAuthenticator(Uri issuer, {JwksFetch? fetch}) async =>
    (await Oidc.discover<ClubDeps>(
      issuer: issuer,
      audience: 'https://api.club.example',
      resolveUser: resolveMember,
      fetch: fetch,
    ));
// #enddocregion production

// #docregion any-of
/// Accepts a JWT or an API key. The first authenticator that recognises the credential decides.
///
/// A bad JWT gets `401`. It does not go to the API keys, because a bad credential must not try a weaker method.
Authenticator<ClubDeps> jwtOrApiKey(BearerJwtAuthenticator<ClubDeps> jwt, ApiKeyLookup<ClubDeps> lookup) =>
    AnyOf<ClubDeps>([jwt, ApiKeyAuthenticator<ClubDeps>(lookup: lookup, environment: 'live')]);
// #enddocregion any-of
