import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// Matches an issue kind with the same code and the same params as [kind].
Matcher sameKind(IssueKind kind) =>
    isA<IssueKind>().having((k) => k.code, 'code', kind.code).having((k) => k.params, 'params', kind.params);

/// Matches a `Recorded` value of [value].
Matcher recorded(Object? value) => isA<Recorded>().having((r) => r.value, 'value', value);
