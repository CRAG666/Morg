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

  test('CRLF lines keep their colors', () {
    const red = Color(0xFFFF0000);
    final colored = RawHighlighter(
      NorgTheme({
        '@neorg.headings.1.prefix': const NorgHighlight(foreground: red),
      }),
      const TextStyle(),
    );
    Color? marker(String text) {
      Color? found;
      colored.highlight(text).visitChildren((span) {
        if (span is TextSpan && span.text == '*') found ??= span.style?.color;
        return true;
      });
      return found;
    }

    expect(marker('* Title\r\nx'), red);
  });
}
