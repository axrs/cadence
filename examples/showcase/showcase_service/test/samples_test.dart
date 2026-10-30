import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:showcase_service/showcase_service.dart';
import 'package:test/test.dart';

void main() {
  // Each contract of a response, one time for each name.
  final contracts = <String, Contract<Object?>>{
    for (final route in showcaseRoutes)
      for (final spec in route.endpoint.responses.values)
        for (final contract in [?spec.contract, for (final (_, versioned) in spec.versions) versioned])
          contract.name: contract,
  };

  for (final contract in contracts.values) {
    test('the rules of ${contract.name} agree with its samples', () => expectRulesAgree(contract));
  }

  for (final route in showcaseRoutes) {
    test('${route.endpoint.name} has a sample request', () {
      expect(sampleRequest(route.endpoint), isPass());
    });
  }
}
