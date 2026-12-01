import 'dart:math';

import 'ast.dart';
import 'parser.dart';
import 'structure.dart';

final _leading = RegExp(r'^[ \t]*');
final _headingPrefix = RegExp(r'^\s*(\*+)(\s+)');
final _nestablePrefix = RegExp(r'^(-+|~+|>+)\s+(\([^)]*\)\s+)?');

int _width(String line) => _leading.firstMatch(line)![0]!.length;

int? _headingColumn(String line) => switch (_headingPrefix.firstMatch(line)) {
  final match? => match[1]!.length + match[2]!.length,
  null => null,
};

(List<int?>, Set<int>) _targets(List<String> lines, List<Block> blocks) {
  final targets = List<int?>.filled(lines.length, null);
  final verbatimContent = <int>{};

  void set(int line, int indent) {
    if (line >= 0 && line < lines.length) targets[line] = indent;
  }

  void fill(int start, int end, int indent) {
    for (var line = start; line < end; line++) {
      set(line, indent);
    }
  }

  int headingContent(Heading heading) =>
      switch (_headingPrefix.firstMatch(lines[heading.line])) {
        final match? => match[1]!.length + match[2]!.length,
        null => 0,
      };

  void verbatim(int start, int end, int column) {
    set(start, column);
    final closed = end - 1 > start && lines[end - 1].trim().startsWith('@end');
    if (closed) set(end - 1, column);
    final content = [
      for (var line = start + 1; line < (closed ? end - 1 : end); line++)
        if (lines[line].trim().isNotEmpty) line,
    ];
    if (content.isEmpty) return;
    final base = content.map((line) => _width(lines[line])).reduce(min);
    for (final line in content) {
      set(line, column + _width(lines[line]) - base);
      verbatimContent.add(line);
    }
  }

  // Headings by line, filled as they are walked: a delimiter's heading is
  // always above it, so finding it is O(1) instead of a walk per delimiter.
  final headingLines = <int, Heading>{};

  void walk(List<Block> blocks, int column) {
    Block? previous;
    for (final block in blocks) {
      final SourceRange(:start, :end) = block.range;
      var tagLine = start - 1;
      for (var tag = 0; tag < block.tags.length; tag++) {
        while (tagLine >= 0 && lines[tagLine].trim().isEmpty) {
          tagLine--;
        }
        set(tagLine--, column);
      }
      switch (block) {
        case Heading(:final line, :final children):
          headingLines[line] = block;
          set(line, 0);
          walk(children, headingContent(block));
        case ListBlock() || QuoteBlock():
          var content = column;
          for (var line = start; line < end; line++) {
            final trimmed = lines[line].trimLeft();
            if (_nestablePrefix.firstMatch(trimmed) case final match?) {
              set(line, column);
              content = column + match[0]!.length;
            } else {
              set(line, content);
            }
          }
        case CodeBlock() ||
            MathBlock() ||
            ImageBlock() ||
            VerbatimTag() ||
            TableBlock() ||
            DocumentMeta():
          verbatim(start, end, column);
        case RangedBlock(children: final nested) ||
            Definition(content: final nested) ||
            Footnote(content: final nested):
          fill(start, end, column);
          walk(nested, column);
        case DelimiterLine(kind: DelimiterKind.weak) when previous is Heading:
          set(start, headingContent(previous));
        case DelimiterLine(kind: DelimiterKind.strong):
          var above = start - 1;
          while (above >= 0 && lines[above].trim().isEmpty) {
            above--;
          }
          final heading = headingLines[above];
          set(
            start,
            above < 0
                ? 0
                : heading != null
                ? headingContent(heading)
                : targets[above] ?? _width(lines[above]),
          );
        default:
          fill(start, end, column);
      }
      previous = block;
    }
  }

  walk(blocks, 0);
  return (targets, verbatimContent);
}

String reindent(
  String source, {
  int start = 0,
  int? end,
  bool dedentExcess = true,
  List<Block>? blocks,
}) {
  final lines = source.split('\n');
  final (targets, verbatimContent) = _targets(
    lines,
    blocks ?? parseNorg(source),
  );
  for (
    var line = start;
    line < min(end ?? lines.length, lines.length);
    line++
  ) {
    final target = targets[line];
    if (target == null || lines[line].trim().isEmpty) continue;
    final current = _width(lines[line]);
    if (target == current || (!dedentExcess && target < current)) continue;
    // Code keeps its own indentation characters (e.g. tabs in a Makefile); it is only shifted.
    lines[line] = !verbatimContent.contains(line)
        ? ' ' * target + lines[line].substring(current)
        : target > current
        ? ' ' * (target - current) + lines[line]
        : lines[line].substring(current - target);
  }
  return lines.join('\n');
}

String reindentChanges(
  String before,
  String after, {
  bool dedentExcess = true,
  List<Block>? beforeBlocks,
}) {
  final old = before.split('\n');
  final lines = after.split('\n');
  var head = 0;
  while (head < old.length && head < lines.length && old[head] == lines[head]) {
    head++;
  }
  if (head == old.length && head == lines.length) return after;
  var tail = 0;
  while (tail < old.length - head &&
      tail < lines.length - head &&
      old[old.length - 1 - tail] == lines[lines.length - 1 - tail]) {
    tail++;
  }
  var start = head;
  var end = max(lines.length - tail, head + 1);
  final changedEnd = end;
  // Where a line of the new text was before, when that is known.
  int? previousLine(int line) => line >= lines.length - tail
      ? line + old.length - lines.length
      : old.length == lines.length
      ? line
      : null;
  // A heading's subtree is reindented only when the heading's content column
  // moved (its level changed or it is new), as neorg does; toggling its TODO
  // or deleting the heading above it leaves the subtree as written.
  bool contentMoved(int line) => switch (previousLine(line)) {
    final before? => _headingColumn(old[before]) != _headingColumn(lines[line]),
    null => true,
  };
  final blocks = beforeBlocks == null
      ? parseNorg(after)
      : reparseNorg(beforeBlocks, before, after);
  for (final block in walkBlocks(blocks)) {
    final (from, to, anchor) = block is Heading
        ? (block.line, subtreeEnd(block), block.line)
        : (block.range.start, block.range.end, null);
    final touched = anchor == null
        ? from < changedEnd && to > head
        : anchor >= head && anchor < changedEnd && contentMoved(anchor);
    if (touched) {
      start = min(start, from);
      end = max(end, to);
    }
  }
  return reindent(
    after,
    start: start,
    end: end,
    dedentExcess: dedentExcess,
    blocks: blocks,
  );
}
