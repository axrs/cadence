// The conformance sample of the README of `cadence_test`. The adapter is the adapter of the guide to conformance.
import 'package:cadence_test/cadence_test.dart';

import '../testing_conformance_test.dart' show ShelfUnderTest;

// #docregion conformance
void main() => runAdapterConformance('ShelfUnderTest', ShelfUnderTest.new);
// #enddocregion conformance
