/// The RFC 9457 problem details of a failed request, as Data.
library;

import 'data.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issue_messages.dart';
import 'issue_path.dart';
import 'issues.dart';

/// Renders issues as the Data of an RFC 9457 problem.
///
/// A codec encodes the Data, for example as `application/problem+json`. The keys are in a fixed sequence, and a
/// key without a value is not in the map.
///
/// ```json
/// {"type": "about:blank", "title": "The request cannot be processed", "status": 422, "requestId": "req_1",
///  "issues": [{"code": "cadence.required", "source": "body", "pointer": "/body/name", "message": "Required"}]}
/// ```
abstract final class Problem {
  /// Returns the problem Data for [issues].
  ///
  /// The issues are the public form of [issues]: if there is an internal issue, the problem has only one
  /// `cadence.internal` issue. The [status] is `issues.status` if you do not give it. The [messages] give the
  /// message of each issue, and the [title] if you do not give it.
  ///
  /// If [showInternal] is `true`, the `cadence.internal` issue has all [issues] as its `causes`. Use it only
  /// for local development. The causes show the internal detail of the server.
  ///
  /// The problem is for the client, so the received values are bounded. See [issueToData] with `forClient`.
  static Map<String, Object?> toData(
    Issues issues, {
    int? status,
    String? requestId,
    String? title,
    String type = 'about:blank',
    IssueMessages messages = const EnglishIssueMessages(),
    bool showInternal = false,
  }) {
    final resolved = status ?? issues.status;
    final public = issues.public;
    final shown = showInternal && !identical(public, issues) ? [Issue(const Internal(), causes: issues)] : public;
    return {
      'type': type,
      'title': title ?? messages.title(resolved),
      'status': resolved,
      'requestId': ?requestId,
      'issues': [for (final issue in shown) issueToData(issue, messages: messages, forClient: true)],
    };
  }

  /// Returns the Data of one [issue] in a problem.
  ///
  /// The keys are `code`, `source`, `pointer`, `message`, `params`, `received`, `hint`, `severity` and `causes`.
  /// The `message` key is only there if you give [messages]. The `severity` key is only there for a warning or a
  /// deprecation. A received value that is not recorded is not in the map.
  ///
  /// If [forClient] is `true`, the received value is bounded:
  ///
  /// * A value from a header or a cookie is not in the map.
  /// * A text longer than [receivedLimit] characters is cut, and ends with `…`.
  /// * Another value whose debug form is longer than [receivedLimit] characters becomes its debug form, cut.
  static Map<String, Object?> issueToData(Issue issue, {IssueMessages? messages, bool forClient = false}) {
    final params = issue.params;
    final causes = issue.causes;
    return {
      'code': issue.code,
      'source': issue.source.name,
      'pointer': ?issue.pointer,
      'message': ?messages?.message(issue),
      if (params.isNotEmpty) 'params': params,
      if (issue.received case Recorded(:final value) when !forClient || !_private.contains(issue.source))
        'received': forClient ? _bounded(value) : (Data.isData(value) ? value : Data.debug(value)),
      'hint': ?_hint(issue.hint),
      if (issue.severity != Severity.error) 'severity': issue.severity.name,
      if (causes != null)
        'causes': [for (final cause in causes) issueToData(cause, messages: messages, forClient: forClient)],
    };
  }

  /// The maximum number of characters of a received value in a problem.
  static const receivedLimit = 64;

  /// The sources whose received values a problem does not show.
  static const _private = {IssueSource.header, IssueSource.cookie};

  static Object? _bounded(Object? value) {
    if (value case null || bool() || num()) return value;
    final text = value is String ? value : Data.debug(value);
    final runes = text.runes;
    if (runes.length > receivedLimit) return '${String.fromCharCodes(runes.take(receivedLimit))}…';
    return Data.isData(value) ? value : text;
  }

  static Map<String, Object?>? _hint(Hint? hint) => switch (hint) {
    null => null,
    DidYouMean(:final candidate) => {'didYouMean': candidate},
    Expected(:final example) => {'expected': example},
    AllowedValues(:final values) => {'allowedValues': values},
    Because(:final reason) => {'because': reason},
    RetryAfter(:final after) => {'retryAfter': after.inSeconds},
    AvailableIn(:final versions) => {
      'availableIn': [for (final version in versions) '$version'],
    },
  };
}
