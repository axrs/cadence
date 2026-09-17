/// The RFC 9457 problem details of a failed request, as Data.
library;

import 'data.dart';
import 'issue.dart';
import 'issues.dart';

/// Renders issues as the Data of an RFC 9457 problem.
///
/// A codec encodes the Data, for example as `application/problem+json`. The keys are in a fixed sequence, and a
/// key without a value is not in the map.
///
/// ```json
/// {"type": "about:blank", "status": 400, "requestId": "req_1",
///  "issues": [{"code": "cadence.required", "source": "body", "pointer": "/body/name"}]}
/// ```
abstract final class Problem {
  /// Returns the problem Data for [issues].
  ///
  /// The issues are the public form of [issues]: if there is an internal issue, the problem has only one
  /// `cadence.internal` issue. The [status] is `issues.status` if you do not give it.
  static Map<String, Object?> toData(
    Issues issues, {
    int? status,
    String? requestId,
    String? title,
    String type = 'about:blank',
  }) => {
    'type': type,
    'title': ?title,
    'status': status ?? issues.status,
    'requestId': ?requestId,
    'issues': [for (final issue in issues.public) issueToData(issue)],
  };

  /// Returns the Data of one [issue] in a problem.
  ///
  /// The keys are `code`, `source`, `pointer`, `params`, `received`, `hint`, `severity` and `causes`. The
  /// `severity` key is only there for a warning or a deprecation. A received value that is not recorded is not in
  /// the map.
  static Map<String, Object?> issueToData(Issue issue) {
    final params = issue.params;
    final causes = issue.causes;
    return {
      'code': issue.code,
      'source': issue.source.name,
      'pointer': ?issue.pointer,
      if (params.isNotEmpty) 'params': params,
      if (issue.received case Recorded(:final value)) 'received': Data.isData(value) ? value : Data.debug(value),
      'hint': ?_hint(issue.hint),
      if (issue.severity != Severity.error) 'severity': issue.severity.name,
      if (causes != null) 'causes': [for (final cause in causes) issueToData(cause)],
    };
  }

  static Map<String, Object?>? _hint(Hint? hint) => switch (hint) {
    null => null,
    DidYouMean(:final candidate) => {'didYouMean': candidate},
    Expected(:final example) => {'expected': example},
    AllowedValues(:final values) => {'allowedValues': values},
    Because(:final reason) => {'because': reason},
    RetryAfter(:final after) => {'retryAfter': after.inSeconds},
  };
}
