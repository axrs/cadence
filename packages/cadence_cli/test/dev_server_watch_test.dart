import 'dart:io';

import 'package:cadence_cli/src/dev_server.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('the dev server watches the service and the lib folder of its contracts package', () {
    final service = Directory('../../examples/shop/shop_service');
    final server = DevServer(File(p.join(service.path, 'bin', 'dev.dart')), service, dart: 'dart');
    final watched = [for (final folder in server.watched) p.normalize(p.absolute(folder.path))];
    expect(watched.first, p.normalize(p.absolute(service.path)));
    expect(watched, contains(p.normalize(p.absolute('../../examples/shop/shop_contracts/lib'))));
    expect(watched, isNot(contains(p.normalize(p.absolute(p.join(service.path, 'lib'))))));
  });

  test('a service with no local package watches only its folder', () {
    final service = Directory('test/fixtures/none');
    final server = DevServer(File('dev.dart'), service, dart: 'dart');
    expect([for (final folder in server.watched) folder.path], [service.path]);
  });
}
