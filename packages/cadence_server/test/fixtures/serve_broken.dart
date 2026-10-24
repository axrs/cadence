/// A server whose app does not build, for the tests of `serveCadence`.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_server/cadence_server.dart';

Future<void> main() => serveCadence<Object?, Object?>(
  () async => Fail(Issues.single(const Inconsistent(['database'], 'no_database'), hint: const Because('no database'))),
  port: 0,
  workers: 2,
);
