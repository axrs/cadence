import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:test/test.dart';

void main() {
  test('letters, digits and underscores make an upload id', () {
    expect(isUploadId('01J_abcXYZ'), isTrue);
  });

  test('an id of the maximum length is an upload id', () {
    expect(isUploadId('a' * maxUploadIdLength), isTrue);
  });

  test('an id longer than the maximum is not an upload id', () {
    expect(isUploadId('a' * (maxUploadIdLength + 1)), isFalse);
  });

  test('an empty text is not an upload id', () {
    expect(isUploadId(''), isFalse);
  });

  test('a path separator is not in an upload id', () {
    expect(isUploadId('../secret'), isFalse);
  });

  test('a hyphen is not in an upload id', () {
    expect(isUploadId('a-b'), isFalse);
  });

  test('a line end is not in an upload id', () {
    expect(isUploadId('abc\n'), isFalse);
  });
}
