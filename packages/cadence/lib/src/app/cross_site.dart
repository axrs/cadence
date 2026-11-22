/// The check of a write from another site: protection from cross-site request forgery.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/raw_request.dart';
import 'cors.dart';

/// The settings of the check of a write from another site. Give them to `SecurityPolicy.strict(crossSite:)`.
///
/// A browser sends the cookies of a site also with a request that a page of another site makes. Thus a page of
/// another site can make a write with the session of the user. The engine refuses such a write with `403` and
/// `CrossSiteRequest`. The check applies to a request with these properties:
///
/// - The method is not safe: not `GET`, `HEAD`, `OPTIONS` or `TRACE`.
/// - The endpoint authenticates the caller (`Authentication.optional` or `required`).
/// - The authenticator of the endpoint reads a cookie (`ReadsCookies`), for example `SessionAuthenticator`.
/// - The endpoint is not in [exempt].
///
/// The engine examines the request headers in this sequence:
///
/// 1. `Sec-Fetch-Site: same-origin` or `none` passes.
/// 2. An `Origin` of the app passes. This is the origin of the request URI, else of the header `Host`. An `Origin`
///    of [origins], or of a CORS origin with `credentials: true`, also passes.
/// 3. `Sec-Fetch-Site: same-site` passes if [sameSite] is `true`.
/// 4. Each other `Sec-Fetch-Site`, and each other `Origin`, gives `403`.
/// 5. A request with no `Sec-Fetch-Site` and no `Origin` passes. A browser sends one of them with each write, so
///    such a request does not come from a page.
final class CrossSiteWrites {
  /// Makes the settings.
  const CrossSiteWrites({this.origins = const {}, this.sameSite = false, this.exempt = const {}});

  /// More origins that can write, for example `https://admin.shop.example`. The form is the form of
  /// `Cors.origins`, also with `*.` before a host.
  final Set<String> origins;

  /// Whether a write from another origin of the same site passes, for example from `https://shop.example` to
  /// `https://api.shop.example`.
  final bool sameSite;

  /// The names of the endpoints that do not get the check. For example, the callback of an OpenID Connect
  /// provider with `response_mode=form_post` gets a `POST` from the site of the provider.
  final Set<String> exempt;

  /// Gives the issue of a write from another site, or `null` if the [request] can pass. The [cors] settings of the
  /// app give more origins. This method does not throw.
  Issue? check(RawRequest request, {Cors? cors}) {
    final site = request.header('sec-fetch-site')?.trim().toLowerCase();
    if (site == 'same-origin' || site == 'none') return null;
    final origin = request.header('origin')?.trim();
    if (origin != null && _trusted(origin, request, cors)) return null;
    if (site == 'same-site' && sameSite) return null;
    if (site == null && origin == null) return null;
    return Issue(CrossSiteRequest(site: site));
  }

  bool _trusted(String origin, RawRequest request, Cors? cors) {
    final uri = request.uri;
    // A runtime gives an absolute URI. Else the header `Host` gives the host, with each scheme of the web.
    final host = request.header('host')?.trim();
    final own = <String>{
      if (uri.host.isNotEmpty) '${uri.scheme}://${uri.host}:${uri.port}',
      if (uri.host.isEmpty && host != null && host.isNotEmpty) ...{'http://$host', 'https://$host'},
    };
    if (Cors.allow(origins: {...own, ...origins}).allows(origin)) return true;
    return cors != null && cors.credentials && cors.allows(origin);
  }

  @override
  String toString() => 'CrossSiteWrites(${[...origins, if (sameSite) 'same-site'].join(', ')})';
}
