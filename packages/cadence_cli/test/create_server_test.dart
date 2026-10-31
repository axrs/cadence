@Tags(['e2e'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/new_project.dart';

void main() {
  testNewProject(
    'server',
    more: (service) async {
      expect(File('$service/pubspec.yaml').readAsStringSync(), contains('cadence_server:'));
      expect(File('$service/test/server_test.dart').existsSync(), isTrue);
    },
  );
}
