@Tags(['e2e'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/new_project.dart';

void main() {
  testNewProject(
    'dart_frog',
    more: (service) async {
      expect(File('$service/routes/notes/[noteId].dart').existsSync(), isTrue);
      expect(File('$service/bin/server.dart').existsSync(), isFalse);
    },
  );
}
