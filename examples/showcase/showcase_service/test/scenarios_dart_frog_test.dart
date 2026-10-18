import 'support/dart_frog_adapters.dart';
import 'support/scenario_runner.dart';

void main() {
  runShowcaseScenarios('dart_frog mode A', DartFrogModeA.new);
  runShowcaseScenarios('dart_frog mode B', DartFrogModeB.new);
}
