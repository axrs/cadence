@Tags(['e2e'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/new_project.dart';

void main() {
  testNewProject(
    'shelf',
    db: 'sqlite',
    more: (service) async {
      expect(File('$service/lib/notes/sqlite_note_store.dart').existsSync(), isTrue);
      expect(File('$service/migrations/V1__notes.sql').existsSync(), isTrue);
      // The service does not depend on Postgres. The lock file of a test has each package of the checkout, so
      // read the pubspec of the service.
      expect(File('$service/pubspec.yaml').readAsStringSync(), isNot(contains('postgres')));
    },
  );
}
