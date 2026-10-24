import 'package:test/test.dart';

import '../example/example.dart';

void main() {
  test('the example app gives a note, and a problem for a note that does not exist', () async {
    final app = buildApp({'nte_1': const Note('Buy milk')}).valueOrNull!;
    expect(await get(app, '/notes/nte_1'), '200 {"text":"Buy milk"}');
    expect(await get(app, '/notes/nte_2'), startsWith('404 {'));
  });
}
