import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:morg/norg/ast.dart';
import 'package:morg/norg/dates.dart';
import 'package:morg/norg/parser.dart';
import 'package:morg/norg/structure.dart';
import 'package:morg/workspace/index.dart';
import 'package:morg/workspace/store.dart';
import 'package:morg/workspace/task_index.dart';

final _store = MemoryStore('tasks', {});

IndexedNote _note(String path, String source) =>
    IndexedNote(NoteRef(_store, path), source, parseNorg(source));

String _randomNote(Random random, DateTime day) {
  const statuses = [' ', 'x', '-', '=', '_', '!', '?', '+'];
  final lines = <String>[];
  for (var i = 0; i < random.nextInt(8); i++) {
    final segments = [
      if (random.nextInt(5) > 0) statuses[random.nextInt(statuses.length)],
      for (final marker in dateMarkers)
        if (random.nextInt(3) == 0)
          '$marker ${norgDate(day.add(Duration(days: random.nextInt(21) - 10)))}',
    ];
    if (segments.isEmpty) segments.add(' ');
    lines.add('- (${segments.join('|')}) task $i ${random.nextInt(4)}');
  }
  return lines.join('\n');
}

// The previous, non-incremental computation.
(List<String>, List<String>, List<String>) _reference(
  Map<String, IndexedNote> notes,
  DateTime day,
) {
  final far = DateTime(9999);
  final all = [
    for (final path in notes.keys.toList()..sort())
      for (final task in notes[path]!.tasks) (path, task),
  ];
  String key(String path, TaskEntry task) => '$path:${task.line}';
  final tasks =
      [
        for (final (path, task) in all)
          if (task.status != null)
            (task.status!.index, task.date('<', today: day) ?? far, path, task),
      ]..sort((a, b) {
        if (a.$1 != b.$1) return a.$1 - b.$1;
        final byDue = a.$2.compareTo(b.$2);
        if (byDue != 0) return byDue;
        final byPath = a.$3.compareTo(b.$3);
        return byPath != 0 ? byPath : a.$4.line - b.$4.line;
      });
  final dated =
      [
        for (final (path, task) in all)
          if (!TaskIndex.closed.contains(task.status))
            for (final marker in dateMarkers)
              if (task.date(marker, today: day) case final date?)
                (date, path, task, marker),
      ]..sort((a, b) {
        final byDate = a.$1.compareTo(b.$1);
        if (byDate != 0) return byDate;
        final byPath = a.$2.compareTo(b.$2);
        if (byPath != 0) return byPath;
        final byLine = a.$3.line - b.$3.line;
        return byLine != 0 ? byLine : a.$4.compareTo(b.$4);
      });
  return (
    [for (final t in tasks) key(t.$3, t.$4)],
    [
      for (final d in dated)
        if (d.$4 == '<' && d.$1.isBefore(day)) '${key(d.$2, d.$3)}${d.$4}',
    ],
    [
      for (final d in dated)
        if (!d.$1.isBefore(day)) '${key(d.$2, d.$3)}${d.$4}',
    ],
  );
}

void main() {
  test('stays equal to a full recomputation as notes change', () {
    final random = Random(5);
    final day = DateTime(2026, 11, 30);
    final notes = <String, IndexedNote>{};
    for (var i = 0; i < 30; i++) {
      final path = 'n$i.norg';
      notes[path] = _note(path, _randomNote(random, day));
    }
    final index = TaskIndex(day, notes.values);
    for (var step = 0; step < 400; step++) {
      final path = 'n${random.nextInt(40)}.norg';
      if (random.nextInt(4) == 0) {
        notes.remove(path);
        index.remove(path);
      } else {
        final note = _note(path, _randomNote(random, day));
        notes[path] = note;
        index.add(note);
      }
      final (tasks, overdue, upcoming) = _reference(notes, day);
      String key(IndexedNote note, TaskEntry task) =>
          '${note.ref.path}:${task.line}';
      expect([
        for (final status in TodoStatus.values)
          for (final item in index.byStatus[status]!) key(item.note, item.task),
      ], tasks);
      expect([
        for (final item in index.overdue)
          '${key(item.note, item.task)}${item.marker}',
      ], overdue);
      expect([
        for (final item in index.upcoming)
          '${key(item.note, item.task)}${item.marker}',
      ], upcoming);
    }
  });

  test('dated quote lines with the same date are both listed', () {
    final day = DateTime(2026, 11, 30);
    final note = _note(
      'q.norg',
      '> call Ana {@ 2026-12-04}\n> email Bob {@ 2026-12-04}',
    );
    final index = TaskIndex(day, [note]);
    expect(index.upcoming, hasLength(note.tasks.length));
    expect(note.tasks.length, 2);
  });
}
