import 'dart:math';

import 'ast.dart';
import 'dates.dart';
import 'targets.dart';

final _headingPrefix = RegExp(r'^(\s*)(\*+)(?=\s)');
final _itemPrefix = RegExp(r'^(\s*)(-+|~+)(?=\s)');

Iterable<Block> walkBlocks(List<Block> blocks) sync* {
  for (final block in blocks) {
    yield block;
    switch (block) {
      case Heading(children: final nested) ||
          RangedBlock(children: final nested) ||
          Definition(content: final nested) ||
          Footnote(content: final nested):
        yield* walkBlocks(nested);
      default:
    }
  }
}

Iterable<Heading> headingsOf(List<Block> blocks) =>
    walkBlocks(blocks).whereType<Heading>();

Heading? headingAt(List<Block> blocks, int line) =>
    headingsOf(blocks).where((heading) => heading.line == line).firstOrNull;

ListItem? listItemAt(List<Block> blocks, int line) =>
    walkBlocks(blocks)
        .whereType<ListBlock>()
        .expand((list) => list.items)
        .where((item) => item.line == line)
        .firstOrNull;

// A heading's carryover tags (#comment, +name) are on the lines above it and
// belong to it, so they move and go with it.
int _taggedStart(Block block, int line, List<String> lines) {
  var start = line;
  for (var tag = 0; tag < block.tags.length; tag++) {
    var above = start - 1;
    while (above >= 0 && lines[above].trim().isEmpty) {
      above--;
    }
    if (above < 0) break;
    start = above;
  }
  return start;
}

Iterable<Heading> _ownHeadings(Heading heading) sync* {
  yield heading;
  for (final child in heading.children.whereType<Heading>()) {
    yield* _ownHeadings(child);
  }
}

int subtreeEnd(Block block) => switch (block) {
  Heading(:final children) => children.fold(
    block.range.end,
    (end, child) => max(end, subtreeEnd(child)),
  ),
  _ => block.range.end,
};

sealed class _Element {
  const _Element();
}

class _HeadingElement extends _Element {
  const _HeadingElement(this.heading, this.siblings);
  final Heading heading;
  final List<Block> siblings;
}

class _ItemElement extends _Element {
  const _ItemElement(this.items, this.index);
  final List<ListItem> items;
  final int index;

  ListItem get item => items[index];

  int get lastDescendant {
    var last = index;
    while (last + 1 < items.length && items[last + 1].level > item.level) {
      last++;
    }
    return last;
  }

  (int, int) get span => (item.line, items[lastDescendant].range.end);

  Iterable<int> get siblings sync* {
    var start = index;
    while (start > 0 && items[start - 1].level >= item.level) {
      start--;
    }
    for (var other = start; other < items.length; other++) {
      if (items[other].level < item.level) return;
      if (items[other].level == item.level) yield other;
    }
  }
}

_Element? _elementAt(List<Block> blocks, int line) {
  for (final block in blocks) {
    final found = switch (block) {
      Heading() when block.line == line => _HeadingElement(block, blocks),
      ListBlock(:final items) => switch (items.indexWhere(
        (item) => item.line == line,
      )) {
        -1 => null,
        final position => _ItemElement(items, position),
      },
      Heading(children: final nested) ||
      RangedBlock(children: final nested) ||
      Definition(content: final nested) ||
      Footnote(content: final nested) => _elementAt(nested, line),
      _ => null,
    };
    if (found != null) return found;
  }
  return null;
}

String? changeLevel(String source, List<Block> blocks, int line, int delta) {
  final lines = source.split('\n');
  final (pattern, start, targets) = switch (_elementAt(blocks, line)) {
    _HeadingElement(:final heading) => (
      _headingPrefix,
      heading.line,
      [for (final nested in _ownHeadings(heading)) nested.line],
    ),
    final _ItemElement element => (
      _itemPrefix,
      element.item.line,
      [
        for (
          var index = element.index;
          index <= element.lastDescendant;
          index++
        )
          element.items[index].line,
      ],
    ),
    null => (null, 0, const <int>[]),
  };
  if (pattern == null) return null;
  final ownLevel = pattern.firstMatch(lines[start])![2]!.length;
  if (ownLevel + delta < 1) return null;
  for (final index in targets) {
    lines[index] = lines[index].replaceFirstMapped(pattern, (match) {
      final marker = match[2]!;
      final level = max(1, marker.length + delta);
      return '${match[1]}${marker[0] * level}';
    });
  }
  return lines.join('\n');
}

String? move(String source, List<Block> blocks, int line, int direction) {
  final lines = source.split('\n');
  final spans = switch (_elementAt(blocks, line)) {
    _HeadingElement(:final heading, :final siblings) => () {
      final headings = siblings.whereType<Heading>().toList();
      final index = headings.indexOf(heading);
      final other = index + direction;
      if (other < 0 || other >= headings.length) return null;
      (int, int) span(Heading heading) =>
          (_taggedStart(heading, heading.line, lines), subtreeEnd(heading));
      return (span(heading), span(headings[other]));
    }(),
    final _ItemElement element => () {
      final siblings = element.siblings.toList();
      final index = siblings.indexOf(element.index);
      final other = index + direction;
      if (other < 0 || other >= siblings.length) return null;
      return (element.span, _ItemElement(element.items, siblings[other]).span);
    }(),
    null => null,
  };
  if (spans == null) return null;
  final (own, other) = spans;
  final (first, second) = own.$1 < other.$1 ? (own, other) : (other, own);
  lines.replaceRange(first.$1, second.$2, [
    ...lines.sublist(second.$1, second.$2),
    ...lines.sublist(first.$2, second.$1),
    ...lines.sublist(first.$1, first.$2),
  ]);
  return lines.join('\n');
}

String? toggleListKind(String source, List<Block> blocks, int line) {
  if (_elementAt(blocks, line) case final _ItemElement element) {
    final lines = source.split('\n');
    final marker = element.item.kind == NestableKind.ordered ? '-' : '~';
    for (final sibling in element.siblings) {
      final itemLine = element.items[sibling].line;
      lines[itemLine] = lines[itemLine].replaceFirstMapped(
        _itemPrefix,
        (match) => '${match[1]}${marker * match[2]!.length}',
      );
    }
    return lines.join('\n');
  }
  return null;
}

String? deleteElement(String source, List<Block> blocks, int line) {
  final lines = source.split('\n');
  final (start, end) = switch (_elementAt(blocks, line)) {
    _HeadingElement(:final heading) => (
      _taggedStart(heading, heading.line, lines),
      subtreeEnd(heading),
    ),
    final _ItemElement element => element.span,
    null => (-1, -1),
  };
  if (start < 0) return null;
  lines.removeRange(start, end);
  final blankAround =
      start > 0 &&
      start < lines.length &&
      lines[start - 1].trim().isEmpty &&
      lines[start].trim().isEmpty;
  if (blankAround) lines.removeAt(start);
  return lines.join('\n');
}

// Kept per heading: a heading row is built on every scroll into view, and a
// heading object only changes when its section is parsed again.
final _headingProgress = Expando<(int, int)>();
const _noProgress = (-1, -1);

(int done, int total)? progressOfHeading(Heading heading) {
  final progress = _headingProgress[heading] ??=
      _progress(
        heading.children.whereType<Heading>().map((child) => child.task),
      ) ??
      _noProgress;
  return progress == _noProgress ? null : progress;
}

List<(int done, int total)?> progressOfItems(List<ListItem> items) {
  final done = List.filled(items.length, 0);
  final total = List.filled(items.length, 0);
  final open = <int>[];
  for (final (index, item) in items.indexed) {
    while (open.isNotEmpty && items[open.last].level >= item.level) {
      open.removeLast();
    }
    if (open.isNotEmpty &&
        items[open.last].level == item.level - 1 &&
        _counted.contains(item.status)) {
      total[open.last]++;
      if (item.status == TodoStatus.done) done[open.last]++;
    }
    open.add(index);
  }
  return [
    for (var index = 0; index < items.length; index++)
      total[index] == 0 ? null : (done[index], total[index]),
  ];
}

const _counted = {
  TodoStatus.done,
  TodoStatus.pending,
  TodoStatus.undone,
  TodoStatus.urgent,
};

(int, int)? _progress(Iterable<TaskExtension?> tasks) {
  final counted = [
    for (final task in tasks)
      if (task?.status case final status? when _counted.contains(status))
        status,
  ];
  if (counted.isEmpty) return null;
  return (
    counted.where((status) => status == TodoStatus.done).length,
    counted.length,
  );
}

String progressLabel((int, int) progress) {
  final (done, total) = progress;
  return '[$done/$total] (${done * 100 ~/ total}%)';
}

const dateMarkers = ['<', '>', '@', '+'];

class TaskEntry {
  TaskEntry(
    this.line,
    this.status,
    this.title,
    this.details, {
    this.recurrence,
  });

  final int line;
  final TodoStatus? status;
  final String title;
  final List<String> details;
  final String? recurrence;
  // Dates depend only on the day they are resolved for, so each is parsed
  // once per day; agenda and task lists then sort without parsing.
  final _dates = <String, ((int, int, int), DateTime?)>{};

  DateTime? date(String marker, {required DateTime today}) {
    final day = (today.year, today.month, today.day);
    if (_dates[marker] case (final cached, final date) when cached == day) {
      return date;
    }
    final date = marker == '+'
        ? switch (recurrence) {
            final text? => parseNorgTimestamp(text, today: today)?.next(today),
            null => null,
          }
        : taskDate(details, marker, today: today);
    _dates[marker] = (day, date);
    return date;
  }

  String? get priority => details
      .where((detail) => detail.startsWith('# '))
      .map((detail) => detail.substring(2).trim())
      .firstOrNull;
}

Iterable<TaskEntry> tasksOf(List<Block> blocks) sync* {
  TaskEntry? entry(int line, TaskExtension? task, List<Inline> title) {
    if (task == null) return null;
    final dated =
        task.recurrence != null ||
        task.details.any(
          (detail) =>
              dateMarkers.any((marker) => detail.startsWith('$marker ')),
        );
    if (task.status == null && !dated) return null;
    return TaskEntry(
      line,
      task.status,
      plainText(title),
      task.details,
      recurrence: task.recurrence,
    );
  }

  Iterable<TaskEntry> timestamps(int line, List<Inline> content) => [
    for (final target in _timestamps(content))
      TaskEntry(line, null, plainText(content).trim(), ['@ $target']),
  ];

  for (final block in walkBlocks(blocks)) {
    final Iterable<TaskEntry?> entries = switch (block) {
      Heading(:final line, :final task, :final title) => [
        entry(line, task, title),
        ...timestamps(line, title),
      ],
      ListBlock(:final items) => [
        for (final item in items) ...[
          entry(item.line, item.task, item.content),
          ...timestamps(item.line, item.content),
        ],
      ],
      Paragraph(:final content) => timestamps(block.range.start, content),
      QuoteBlock(lines: final quoteLines) => [
        for (final quote in quoteLines)
          ...timestamps(block.range.start, quote.content),
      ],
      Definition(:final task, :final term) => [
        entry(block.range.start, task, term),
      ],
      Footnote(:final task, :final title) => [
        entry(block.range.start, task, [TextInline(title)]),
      ],
      _ => const <TaskEntry?>[],
    };
    yield* entries.nonNulls;
  }
}

Iterable<String> _timestamps(List<Inline> nodes) sync* {
  for (final node in nodes) {
    switch (node) {
      case LinkInline(:final target) when target.startsWith('@ '):
        yield target.substring(2).trim();
      case StyledInline(children: final nested) ||
          AnchorInline(description: final nested):
        yield* _timestamps(nested);
      default:
    }
  }
}

DateTime? taskDate(
  List<String> details,
  String marker, {
  required DateTime today,
}) => switch (details
    .where((detail) => detail.startsWith('$marker '))
    .firstOrNull) {
  final detail? => parseNorgDate(detail.substring(2), today: today),
  null => null,
};
