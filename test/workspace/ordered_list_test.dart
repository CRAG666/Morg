import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:morg/workspace/ordered_list.dart';

void main() {
  test('behaves like a sorted list under random adds and removes', () {
    final random = Random(3);
    final list = OrderedList<int>((a, b) => a.compareTo(b));
    final reference = <int>[];
    for (var step = 0; step < 20000; step++) {
      final value = random.nextInt(500);
      if (random.nextInt(3) == 0) {
        expect(list.remove(value), reference.remove(value), reason: 'remove');
      } else if (!reference.contains(value)) {
        list.add(value);
        reference
          ..add(value)
          ..sort();
      } else {
        list.add(value);
      }
      expect(list.length, reference.length);
      if (reference.isNotEmpty) {
        final index = random.nextInt(reference.length);
        expect(list[index], reference[index]);
      }
    }
    expect(list.toList(), reference);
  });

  test('positions outside the list are rejected', () {
    final list = OrderedList<int>((a, b) => a.compareTo(b))..add(1);
    expect(() => list[1], throwsRangeError);
    expect(() => list[-1], throwsRangeError);
  });
}
