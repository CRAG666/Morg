import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/raw_highlight.dart';
import 'package:morg/theme/norg_theme.dart';

void main() {
  final highlighter = RawHighlighter(NorgTheme({}), const TextStyle());

  for (final source in ['a *||* b', '[a{b]{x}', '[a{b]{x} and {y}[c{d]']) {
    test('highlighting keeps "$source" as written', () {
      expect(highlighter.highlight(source).toPlainText(), source);
    });
  }
}
