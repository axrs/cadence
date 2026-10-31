@Tags(['e2e'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/new_project.dart';

void main() {
  testNewProject(
    'relic',
    more: (service) async {
      expect(File('$service/pubspec.yaml').readAsStringSync(), contains('cadence_relic:'));
      expect(File('$service/bin/server.dart').readAsStringSync(), contains('serveRelic('));
    },
  );
}
