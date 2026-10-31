@Tags(['e2e'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/new_project.dart';

void main() {
  testNewProject(
    'shelf',
    db: 'postgres',
    more: (service) async => expect(File('$service/lib/notes/pg_note_store.dart').existsSync(), isTrue),
  );
}
