import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/page_range.dart';

void main() {
  test('reads page choices', () {
    expect(parsePageRange('1-3, 5', 9), {0, 1, 2, 4});
    expect(parsePageRange('7-', 9), {6, 7, 8});
    expect(parsePageRange('-2', 9), {0, 1});
    expect(parsePageRange('1 3', 9), {0, 2});
    expect(parsePageRange('2 - 4', 9), {1, 2, 3});
    for (final bad in ['', '0', '10', '3-1', 'a', '1-99', '-', '99999999999999999999', '1-99999999999999999999']) {
      expect(parsePageRange(bad, 9), null, reason: bad);
    }
  });
  test('writes page choices', () {
    expect(formatPageRange({4, 0, 1, 2}), '1-3, 5');
    expect(formatPageRange({}), '');
  });
}
