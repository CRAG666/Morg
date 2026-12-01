import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:morg/norg/ast.dart';
import 'package:morg/norg/parser.dart';
import 'package:morg/norg/targets.dart';

// Every block field, position and child, so two trees compare equal only if
// they are the same parse.
String dump(List<Block> blocks) {
  final out = StringBuffer();
  void inlines(List<Inline> nodes) => out.write('"${plainText(nodes)}"');
  void walk(List<Block> blocks, int depth) {
    for (final block in blocks) {
      out.write(
        '\n${'  ' * depth}${block.runtimeType} ${block.range.start}-'
        '${block.range.end} tags=${block.tags.map((t) => '${t.name}:${t.params}').join(',')} ',
      );
      switch (block) {
        case Heading():
          out.write('L${block.level} line=${block.line} ${block.status} ');
          inlines(block.title);
          walk(block.children, depth + 1);
        case ListBlock(:final items):
          for (final item in items) {
            out.write(
              '[${item.kind} ${item.level} ${item.line} '
              '${item.range.start}-${item.range.end} ${item.status} '
              '${item.task?.details} ',
            );
            inlines(item.content);
            out.write(']');
          }
        case Paragraph(:final content):
          inlines(content);
        case QuoteBlock(:final lines):
          for (final line in lines) {
            out.write('[${line.level} ');
            inlines(line.content);
            out.write(']');
          }
        case CodeBlock():
          out.write('${block.language}:${block.code}');
        case Definition():
          inlines(block.term);
          out.write(' ${block.ranged}');
          walk(block.content, depth + 1);
        case Footnote():
          out.write('${block.title} ${block.ranged}');
          walk(block.content, depth + 1);
        case RangedBlock():
          out.write('${block.name} ${block.params}');
          walk(block.children, depth + 1);
        case DocumentMeta(:final fields):
          out.write(fields);
        case TableBlock(:final rows):
          out.write([for (final row in rows) row.map(plainText).join('|')]);
        case MathBlock(:final tex):
          out.write(tex);
        case ImageBlock():
          out.write('${block.format}:${block.data}');
        case InfirmTag():
          out.write('${block.name}:${block.params}');
        case DelimiterLine():
          out.write('${block.kind}:${block.length}');
        case VerbatimTag():
      }
    }
  }

  walk(blocks, 0);
  return out.toString();
}

const _atoms = [
  '* H',
  '** H2',
  '*** H3',
  '* ( ) Task',
  '** (x) Done',
  '- item',
  '-- nested',
  '- ( ) todo',
  '~ ordered',
  '> quote',
  '>> deeper',
  '\$ term',
  '^ note',
  '\$\$ ranged',
  '\$\$',
  '^^ foot',
  '^^',
  '@code dart',
  'void f() {}',
  '@end',
  '|group g',
  '|comment',
  'a comment',
  '|end',
  '|example',
  '@document.meta',
  'title: x',
  '===',
  '---',
  '___',
  '#comment',
  '+name x',
  '.image a.png',
  '.toc',
  'Plain text here.',
  'more *bold* text',
  '{* H}[link]',
  '',
  '',
  '',
  '   indented',
  '\ttab',
  '@table',
  '| a | b |',
];

String _randomLines(Random random, int count) =>
    [for (var i = 0; i < count; i++) _atoms[random.nextInt(_atoms.length)]]
        .join('\n');

String _edit(Random random, String source) {
  final lines = source.split('\n');
  final start = random.nextInt(lines.length + 1);
  final removed = min(lines.length - start, random.nextInt(4));
  switch (random.nextInt(4)) {
    case 0 when start < lines.length:
      final line = lines[start];
      final at = line.isEmpty ? 0 : random.nextInt(line.length + 1);
      lines[start] =
          '${line.substring(0, at)}${_atoms[random.nextInt(_atoms.length)].split('').firstOrNull ?? 'x'}${line.substring(at)}';
    default:
      lines.replaceRange(start, start + removed, [
        if (random.nextBool())
          for (final line in _randomLines(
            random,
            random.nextInt(4),
          ).split('\n'))
            line,
      ]);
  }
  return lines.join('\n');
}

void main() {
  test('reparsing an edit gives the same tree as a full parse', () {
    final random = Random(17);
    final sources = <String>[
      for (var i = 0; i < 400; i++)
        _randomLines(random, 5 + random.nextInt(40)),
    ];
    for (final root in [
      '/home/think-crag/Documents/Org',
      'assets/docs',
    ]) {
      final folder = Directory(root);
      if (!folder.existsSync()) continue;
      for (final file in folder.listSync(recursive: true)) {
        if (file is File && file.path.endsWith('.norg')) {
          sources.add(file.readAsStringSync());
        }
      }
    }
    var checked = 0;
    for (final original in sources) {
      var before = original;
      var blocks = parseNorg(before);
      for (var step = 0; step < 40; step++) {
        final after = _edit(random, before);
        final incremental = reparseNorg(blocks, before, after);
        final full = parseNorg(after);
        expect(
          dump(incremental),
          dump(full),
          reason: 'before:\n$before\n---- after:\n$after',
        );
        checked++;
        before = after;
        blocks = incremental;
      }
    }
    // 400 random documents x 40 edits, plus the real notes when present.
    expect(checked, greaterThanOrEqualTo(400 * 40));
  });
}
