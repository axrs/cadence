// The fixtures of `prefer_generated_contracts`.
//
// A comment `expect_lint: <rule>` tells that the rule finds the next line.
import 'package:cadence_contract/cadence_contract.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

// expect_lint: prefer_generated_contracts
const RequestContract<String> written = RequestContract(name: 'IncomingWritten', read: _readId);

// A dot shorthand is a contract too.
// expect_lint: prefer_generated_contracts
const RequestContract<String> shorthand = .new(name: 'IncomingShorthand', read: _readId);

Checked<String> _readName(ObjectReader f) {
  final name = f.required('name', const TextRule());
  return f.build(() => name.value);
}

// A rule of an object that is not in a contract.
// expect_lint: prefer_generated_contracts
const ObjectRule<String> loose = .new(_readName);
