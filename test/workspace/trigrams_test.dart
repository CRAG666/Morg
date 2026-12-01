import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:morg/workspace/trigrams.dart';

void main() {
  final random = Random(9);
  String text(int length) => String.fromCharCodes([
    for (var i = 0; i < length; i++) 97 + random.nextInt(26),
  ]);

  test('every substring of a text passes its signature', () {
    for (var round = 0; round < 300; round++) {
      final source = '${text(random.nextInt(4000))} ñandú😀 ${text(50)}';
      final signature = trigramSignature(source);
      for (var probe = 0; probe < 50; probe++) {
        final start = random.nextInt(source.length);
        final end = min(source.length, start + 1 + random.nextInt(12));
        expect(mayContain(signature, source.substring(start, end)), isTrue);
      }
    }
  });

  test('absent terms are mostly ruled out', () {
    final source = text(5000);
    final signature = trigramSignature(source);
    var passed = 0;
    var absent = 0;
    for (var probe = 0; probe < 5000; probe++) {
      final term = text(6);
      if (source.contains(term)) continue;
      absent++;
      if (mayContain(signature, term)) passed++;
    }
    expect(passed / absent, lessThan(0.05));
  });
}
