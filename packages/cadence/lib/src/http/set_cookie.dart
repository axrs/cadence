/// A cookie that a response sets, with safe defaults.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

/// The `SameSite` attribute of a cookie: when a browser sends the cookie with a request from another site.
enum SameSite {
  /// The browser sends the cookie only with a request from the same site.
  strict('Strict'),

  /// The browser also sends the cookie when the user follows a link from another site to the app.
  lax('Lax'),

  /// The browser sends the cookie with each request. The cookie must also be `Secure`.
  none('None');

  const SameSite(this.text);

  /// The value of the attribute, for example `Lax`.
  final String text;
}

/// The prefix of the name of a cookie. A browser refuses a cookie with a prefix that does not obey its rules.
enum CookiePrefix {
  /// `__Host-`: the cookie is `Secure`, has `Path=/` and has no `Domain`. Only the host that set it gets it.
  host('__Host-'),

  /// `__Secure-`: the cookie is `Secure`.
  secure('__Secure-'),

  /// No prefix.
  none('');

  const CookiePrefix(this.text);

  /// The text before the name, for example `__Host-`.
  final String text;
}

/// A cookie that a response sets: the value of one `Set-Cookie` header.
///
/// [SetCookie.of] makes a cookie with safe defaults: the prefix `__Host-`, `Path=/`, `Secure`, `HttpOnly` and
/// `SameSite=Lax`. Give the cookie to a reply with `Reply.cookie`:
///
/// ```dart
/// Reply.from(SetCookie.of('session', id), (cookie) => Reply.noContent().cookie(cookie));
/// ```
final class SetCookie {
  const SetCookie._({
    required this.name,
    required this.value,
    required this.path,
    required this.domain,
    required this.maxAge,
    required this.httpOnly,
    required this.secure,
    required this.sameSite,
  });

  /// The largest size of the name and the value together, in bytes. A browser ignores a larger cookie.
  static const maxBytes = 4096;

  /// Makes the cookie [name] with the [value]. This method does not throw.
  ///
  /// Give [name] without its [prefix]. The name of the cookie is the text of [prefix], then [name]. The value must
  /// have only the characters of RFC 6265: printable ASCII with no space, `"`, `,`, `;` or `\`. Encode other data,
  /// for example with base64url.
  ///
  /// If you do not give [maxAge], the cookie is a session cookie: the browser removes it when it closes.
  ///
  /// If a part is not correct, returns a `Fail` with one `ContractViolation` for `Set-Cookie`. Its causes give each
  /// issue. The status of the issue is 500, because the app made the cookie.
  static Checked<SetCookie> of(
    String name,
    String value, {
    CookiePrefix prefix = .host,
    String path = '/',
    String? domain,
    Duration? maxAge,
    bool httpOnly = true,
    bool secure = true,
    SameSite sameSite = .lax,
  }) {
    final cookie = SetCookie._(
      name: '${prefix.text}$name',
      value: value,
      path: path,
      domain: domain,
      maxAge: maxAge,
      httpOnly: httpOnly,
      secure: secure,
      sameSite: sameSite,
    );
    final issues = [..._nameIssues(name), ...cookie._valueIssues(), ...cookie._attributeIssues(prefix)];
    if (Issues.tryOf(issues) case final causes?) {
      return Fail(Issues.of(Issue(const ContractViolation('Set-Cookie', direction: .outgoing), causes: causes)));
    }
    return Pass(cookie);
  }

  /// Gives the issue of the [kind] at the field [at].
  static Issue _issue(IssueKind kind, String at) => Issue(kind, at: IssuePath.root / at, source: .internal);

  /// Gives the issues of the [name] without its prefix: it must be a token, and it must not have a prefix.
  static List<Issue> _nameIssues(String name) {
    final lower = name.toLowerCase();
    return [
      if (name.isEmpty)
        _issue(const Required(), 'name')
      else if (!name.codeUnits.every(_isTokenChar))
        _issue(const InvalidFormat(Format.pattern('cookie name')), 'name'),
      if (lower.startsWith('__host-') || lower.startsWith('__secure-'))
        _issue(const Inconsistent(['name', 'prefix'], 'give the name without the prefix'), 'name'),
    ];
  }

  /// Gives the issues of the value: its characters, and the size of the name and the value.
  List<Issue> _valueIssues() => [
    if (!value.codeUnits.every(_isValueChar)) _issue(const InvalidFormat(Format.pattern('cookie value')), 'value'),
    if (utf8.encode(name).length + utf8.encode(value).length > maxBytes)
      _issue(const TooLarge(Bound(measure: .bytes, limit: maxBytes)), 'value'),
  ];

  /// Gives the issues of the attributes, and of the attributes that the [prefix] and `SameSite=None` need.
  List<Issue> _attributeIssues(CookiePrefix prefix) {
    final domain = this.domain;
    return [
      if (!path.startsWith('/') || !path.codeUnits.every(_isPathChar))
        _issue(const InvalidFormat(Format.pattern('cookie path')), 'path'),
      if (domain != null && (domain.isEmpty || !domain.codeUnits.every(_isDomainChar)))
        _issue(const InvalidFormat(Format.pattern('cookie domain')), 'domain'),
      if (maxAge?.isNegative ?? false) _issue(const TooSmall(Bound(measure: .value, limit: 0)), 'maxAge'),
      if (prefix != .none && !secure)
        _issue(Inconsistent(const ['prefix', 'secure'], 'the prefix ${prefix.text} needs Secure'), 'secure'),
      if (prefix == .host && path != '/')
        _issue(const Inconsistent(['prefix', 'path'], 'the prefix __Host- needs Path=/'), 'path'),
      if (prefix == .host && domain != null)
        _issue(const Inconsistent(['prefix', 'domain'], 'the prefix __Host- does not allow Domain'), 'domain'),
      if (sameSite == .none && !secure)
        _issue(const Inconsistent(['sameSite', 'secure'], 'SameSite=None needs Secure'), 'sameSite'),
    ];
  }

  /// Makes a cookie that removes the cookie [name] from the browser. This method does not throw.
  ///
  /// The cookie has an empty value, `Max-Age=0` and an `Expires` date in the past. Give the same [prefix], [path]
  /// and [domain] as the cookie that you remove, else the browser keeps it. The checks are the same as in [of].
  ///
  /// If a part is not correct, gives a `Fail`, as [of] does.
  static Checked<SetCookie> expire(
    String name, {
    CookiePrefix prefix = .host,
    String path = '/',
    String? domain,
    bool httpOnly = true,
    bool secure = true,
    SameSite sameSite = .lax,
  }) => of(
    name,
    '',
    prefix: prefix,
    path: path,
    domain: domain,
    maxAge: .zero,
    httpOnly: httpOnly,
    secure: secure,
    sameSite: sameSite,
  );

  /// The name of the cookie, with its prefix. For example `__Host-session`.
  final String name;

  /// The value of the cookie. It is empty if the cookie removes a cookie.
  final String value;

  /// The `Path` attribute.
  final String path;

  /// The `Domain` attribute, or `null`. Without a domain, only the host that set the cookie gets it.
  final String? domain;

  /// The `Max-Age` attribute, or `null` for a session cookie.
  final Duration? maxAge;

  /// Whether the cookie has `HttpOnly`. Then the scripts of the page cannot read it.
  final bool httpOnly;

  /// Whether the cookie has `Secure`. Then the browser sends it only over HTTPS.
  final bool secure;

  /// The `SameSite` attribute.
  final SameSite sameSite;

  /// Whether the cookie removes the cookie [name]: its [maxAge] is zero.
  bool get removes => maxAge == .zero;

  /// The value of the `Set-Cookie` header.
  String get header {
    final out = StringBuffer('$name=$value; Path=$path');
    if (domain case final domain?) out.write('; Domain=$domain');
    if (maxAge case final maxAge?) out.write('; Max-Age=${maxAge.inSeconds}');
    if (removes) out.write('; Expires=Thu, 01 Jan 1970 00:00:00 GMT');
    if (secure) out.write('; Secure');
    if (httpOnly) out.write('; HttpOnly');
    out.write('; SameSite=${sameSite.text}');
    return out.toString();
  }

  /// The name of the cookie. The text does not show the value, because the value can be a secret.
  @override
  String toString() => 'SetCookie($name)';

  // RFC 9110, section 5.6.2: a token character.
  static bool _isTokenChar(int c) =>
      (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5a) ||
      (c >= 0x61 && c <= 0x7a) ||
      "!#\$%&'*+-.^_`|~".codeUnits.contains(c);

  // RFC 6265, section 4.1.1: a `cookie-octet`.
  static bool _isValueChar(int c) =>
      c == 0x21 ||
      (c >= 0x23 && c <= 0x2b) ||
      (c >= 0x2d && c <= 0x3a) ||
      (c >= 0x3c && c <= 0x5b) ||
      (c >= 0x5d && c <= 0x7e);

  // RFC 6265, section 4.1.1: a character of `path-value`, which is a printable character other than `;`.
  static bool _isPathChar(int c) => c >= 0x20 && c <= 0x7e && c != 0x3b;

  // A letter, a digit, `-` or `.`.
  static bool _isDomainChar(int c) =>
      (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) || c == 0x2d || c == 0x2e;
}
