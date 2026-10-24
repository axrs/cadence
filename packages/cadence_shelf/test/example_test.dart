import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

import '../example/example.dart';

void main() {
  test('the shelf handler of the example gives a note, and a problem for a note that does not exist', () async {
    final handler = handlerOf(buildApp().valueOrNull!);
    final found = await handler(shelf.Request('GET', Uri.parse('http://localhost/notes/nte_1')));
    expect((found.statusCode, await found.readAsString()), (200, '{"text":"Buy milk"}'));
    final missing = await handler(shelf.Request('GET', Uri.parse('http://localhost/notes/nte_2')));
    expect(missing.statusCode, 404);
  });
}
