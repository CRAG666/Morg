import 'package:flutter_test/flutter_test.dart';
import 'package:morg/norg/indent.dart';

const messy = '''* Heading one
text at zero
- item at zero
continued at zero
        too far right
** (x) Sub heading
sub text
  - item
  -- nested
     @code lua
  print(1)
@end
---
back in one''';

// Indentation produced by neorg's core.esupports.indent for the same text.
const formatted = '''* Heading one
  text at zero
  - item at zero
    continued at zero
    too far right
** (x) Sub heading
   sub text
   - item
   -- nested
   @code lua
   print(1)
   @end
   ---
  back in one''';

void main() {
  test('reindents like neorg', () {
    expect(reindent(messy), formatted);
  });

  test('formatting is idempotent', () {
    expect(reindent(formatted), formatted);
  });

  test('without dedent_excess, lines too far right stay', () {
    expect(
      reindent(messy, dedentExcess: false).split('\n')[4],
      '        too far right',
    );
  });

  test('only the changed element is reindented', () {
    const before = '* A\ntext left alone\n* B\n  old';
    const after = '* A\ntext left alone\n* B\nnew';
    expect(reindentChanges(before, after), '* A\ntext left alone\n* B\n  new');
  });

  test('code keeps its tabs when it is shifted', () {
    expect(
      reindent('* H\n@code make\nall:\n\tgcc main.c\n@end'),
      '* H\n  @code make\n  all:\n  \tgcc main.c\n  @end',
    );
  });

  test('changing a heading TODO leaves its subtree as written', () {
    const before = '* ( ) Project\n    hand aligned\n** Child\n      aligned\n';
    final after = before.replaceFirst('( )', '(x)');
    expect(reindentChanges(before, after), after);
  });

  test('deleting a heading leaves the next subtree as written', () {
    const before = '* A\n  a\n* B\n      b custom\n';
    const after = '* B\n      b custom\n';
    expect(reindentChanges(before, after), after);
  });

  test('a heading whose level changed reindents its content', () {
    const before = '* A\n  text\n';
    const after = '** A\n  text\n';
    expect(reindentChanges(before, after), '** A\n   text\n');
  });
}
