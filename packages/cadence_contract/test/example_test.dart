import 'package:test/test.dart';

import '../example/example.dart';

void main() {
  test('the example reads a good note, and gives each issue of a bad note', () {
    expect(
      describe({
        'text': '  Buy milk ',
        'tags': ['home'],
      }),
      'note "Buy milk" with the tags [home]',
    );
    expect(
      describe({
        'text': '',
        'tags': ['a', 'a'],
        'colour': 'red',
      }),
      'cadence.too_small at /body/text, cadence.duplicate_item at /body/tags/1, cadence.unknown_field at /body/colour',
    );
  });
}
