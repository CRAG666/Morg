import '../norg/ast.dart';
import '../norg/structure.dart';
import 'index.dart';
import 'ordered_list.dart';

class TaskItem {
  TaskItem(this.note, this.task, this.due);

  final IndexedNote note;
  final TaskEntry task;
  final DateTime due;
}

class DatedItem {
  DatedItem(this.note, this.task, this.marker, this.date);

  final IndexedNote note;
  final TaskEntry task;
  final String marker;
  final DateTime date;
}

final _far = DateTime(9999);

int _byPlace(IndexedNote a, int lineA, IndexedNote b, int lineB) {
  final byPath = a.ref.path.compareTo(b.ref.path);
  return byPath != 0 ? byPath : lineA - lineB;
}

int compareTasks(TaskItem a, TaskItem b) {
  final byDue = a.due.compareTo(b.due);
  return byDue != 0
      ? byDue
      : _byPlace(a.note, a.task.line, b.note, b.task.line);
}

int compareDated(DatedItem a, DatedItem b) {
  final byDate = a.date.compareTo(b.date);
  if (byDate != 0) return byDate;
  final byPlace = _byPlace(a.note, a.task.line, b.note, b.task.line);
  return byPlace != 0 ? byPlace : a.marker.compareTo(b.marker);
}

// The workspace's tasks kept sorted as notes change, for one day (relative
// dates resolve against it). Each status has its own list ordered by due
// date, so the task list for any choice of statuses is those lists in turn;
// the agenda is its overdue and upcoming lists. A changed note costs
// O(k log T) for its k tasks, and showing a row costs O(log T): nothing is
// re-sorted or recomputed when the index publishes.
class TaskIndex {
  TaskIndex(this.day, Iterable<IndexedNote> notes) {
    notes.forEach(add);
  }

  static const closed = {TodoStatus.done, TodoStatus.cancelled};

  final DateTime day;
  final byStatus = {
    for (final status in TodoStatus.values)
      status: OrderedList<TaskItem>(compareTasks),
  };
  final overdue = OrderedList<DatedItem>(compareDated);
  final upcoming = OrderedList<DatedItem>(compareDated);
  final _entries = <String, (List<TaskItem>, List<DatedItem>)>{};

  (List<TaskItem>, List<DatedItem>) itemsOf(IndexedNote note) => (
    [
      for (final task in note.tasks)
        if (task.status != null)
          TaskItem(note, task, task.date('<', today: day) ?? _far),
    ],
    [
      for (final task in note.tasks)
        if (!closed.contains(task.status))
          for (final marker in dateMarkers)
            if (task.date(marker, today: day) case final date?)
              if (!date.isBefore(day) || marker == '<')
                DatedItem(note, task, marker, date),
    ],
  );

  (List<TaskItem>, List<DatedItem>) entriesOf(String path) =>
      _entries[path] ?? (const [], const []);

  void add(IndexedNote note) {
    remove(note.ref.path);
    final (tasks, dated) = itemsOf(note);
    for (final item in tasks) {
      byStatus[item.task.status]!.add(item);
    }
    for (final item in dated) {
      (item.date.isBefore(day) ? overdue : upcoming).add(item);
    }
    _entries[note.ref.path] = (tasks, dated);
  }

  void remove(String path) {
    final (tasks, dated) = _entries.remove(path) ?? (const [], const []);
    for (final item in tasks) {
      byStatus[item.task.status]!.remove(item);
    }
    for (final item in dated) {
      (item.date.isBefore(day) ? overdue : upcoming).remove(item);
    }
  }
}
