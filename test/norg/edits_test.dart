import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:morg/norg/ast.dart';
import 'package:morg/norg/edits.dart';
import 'package:morg/norg/parser.dart';

String cycle(String source, int line) =>
    cycleTodo(source, parseNorg(source), line);

void main() {
  test('cycling follows neorg: undone, done, pending', () {
    expect(cycle('- ( ) a', 0), '- (x) a');
    expect(cycle('- (x) a', 0), '- (-) a');
    expect(cycle('- (-) a', 0), '- ( ) a');
  });

  test('children follow their parent and the parent is recomputed', () {
    const source = '- ( ) parent\n-- ( ) one\n-- (x) two';
    expect(
      setTodo(source, parseNorg(source), 0, TodoStatus.onHold),
      '- (=) parent\n-- (=) one\n-- (=) two',
    );
    expect(cycle(source, 1), '- (x) parent\n-- (x) one\n-- (x) two');
  });

  test('setting a status keeps the other extension segments', () {
    const source = '- (# B| ) three';
    expect(
      setTodo(source, parseNorg(source), 0, TodoStatus.done),
      '- (# B|x) three',
    );
  });

  test('due dates are added and removed', () {
    final dated = setTaskDate('- ( ) a', 0, '<', DateTime(2026, 10, 30));
    expect(dated, '- ( |< Fri, 30 Oct 2026) a');
    expect(setTaskDate(dated, 0, '<', null), '- ( ) a');
  });

  test('a due date can carry a time', () {
    expect(
      setTaskDate(
        '- ( ) a',
        0,
        '<',
        DateTime(2026, 10, 30, 18, 5),
        withTime: true,
      ),
      '- ( |< Fri, 30 Oct 2026 18:05) a',
    );
  });

  test('metadata shown inside a code block is not updated', () {
    const source = '@code norg\n@document.meta\nupdated: old\n@end\n';
    expect(touchUpdated(source, DateTime(2026)), source);
  });

  test('saving refreshes the updated field of the metadata', () {
    const source = '@document.meta\nupdated: old\n@end\n';
    expect(
      touchUpdated(source, DateTime(2026, 1, 2, 3, 4, 5)),
      startsWith('@document.meta\nupdated: 2026-01-02T03:04:05'),
    );
  });

  test('the updated field is refreshed in CRLF notes too', () {
    const source = '@document.meta\r\nupdated: old\r\n@end\r\n';
    expect(
      touchUpdated(source, DateTime(2026, 1, 2, 3, 4, 5)),
      startsWith('@document.meta\r\nupdated: 2026-01-02T03:04:05'),
    );
    expect(touchUpdated(source, DateTime(2026)).split('\n')[1], endsWith('\r'));
  });

  test('the updated field is found as by scanning every line', () {
    String reference(String source, DateTime now) {
      final lines = source.split('\n');
      var start = -1;
      for (var index = 0; index < lines.length && start < 0; index++) {
        final tag = lines[index].trim();
        if (tag == '@document.meta') {
          start = index;
        } else if (tag.startsWith('@') && tag != '@end') {
          while (index + 1 < lines.length &&
              lines[index + 1].trim() != '@end') {
            index++;
          }
        }
      }
      if (start < 0) return source;
      for (var index = start + 1; index < lines.length; index++) {
        if (lines[index].trim() == '@end') break;
        final match = RegExp(r'^(\s*updated\s*:\s*)[^\r]*')
            .firstMatch(lines[index]);
        if (match != null) {
          lines[index] = lines[index].replaceRange(
            match.start,
            match.end,
            '${match[1]}${norgTimestamp(now)}',
          );
          return lines.join('\n');
        }
      }
      return source;
    }

    const atoms = [
      '@document.meta',
      '@end',
      '@code',
      'updated: x',
      ' updated : y\r',
      'title: t',
      'text',
      '',
      '\r',
    ];
    final random = Random(4);
    final now = DateTime(2026, 1, 2, 3, 4, 5);
    for (var round = 0; round < 20000; round++) {
      final source = [
        for (var i = 0; i < random.nextInt(10); i++)
          atoms[random.nextInt(atoms.length)],
      ].join('\n');
      expect(touchUpdated(source, now), reference(source, now), reason: source);
    }
  });
}
