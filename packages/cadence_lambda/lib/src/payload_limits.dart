/// The limit of the request payload of AWS Lambda.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The largest request body, in bytes, that a Lambda invocation can carry.
///
/// The payload of an invocation is 6 MB at most. The integration encodes a binary body as base64, which makes it a
/// third larger. Thus a body of more than 4.5 MB (4,718,592 bytes) does not fit.
const lambdaBodyLimit = 6 * 1024 * 1024 * 3 ~/ 4;

/// Gives a warning for each body limit of [app] that is larger than [lambdaBodyLimit].
///
/// - If `SecurityPolicy.limits.bodyBytes` is larger, there is one warning at the setting `security`.
/// - If the `maxBodyBytes` of an endpoint is larger, there is one warning at the route of the endpoint.
///
/// Each warning is `Inconsistent` with the rule `lambda_payload`. Lambda refuses such a body before the app can
/// give `413`. Set the limit to [lambdaBodyLimit] or less. `App.build` does not give this warning, because the limit
/// is correct on a server.
List<Issue> bodyLimitWarnings(App<Object?, Object?> app) {
  final startup = StartupIssues();
  const inconsistent = Inconsistent(['maxBodyBytes'], 'lambda_payload');
  final standard = app.security.limits.bodyBytes;
  if (standard > lambdaBodyLimit) {
    startup.setting(
      'security',
      inconsistent,
      'The body limit of the app is $standard bytes, but a Lambda invocation carries a body of at most '
          '$lambdaBodyLimit bytes. Set RequestLimits.bodyBytes to $lambdaBodyLimit or less.',
      severity: Severity.warning,
    );
  }
  final seen = <String>{};
  for (final route in app.routes) {
    final endpoint = route.endpoint;
    final limit = endpoint.maxBodyBytes;
    if (limit != null && limit > lambdaBodyLimit && seen.add(endpoint.name)) {
      startup.route(
        endpoint.name,
        inconsistent,
        '${endpoint.routeKey} accepts a body of $limit bytes, but a Lambda invocation carries a body of at most '
        '$lambdaBodyLimit bytes. Set maxBodyBytes to $lambdaBodyLimit or less.',
        severity: Severity.warning,
      );
    }
  }
  return startup.warnings;
}
