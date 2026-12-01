import '../norg/ast.dart';
import '../norg/structure.dart';
import 'index.dart';
import 'ordered_list.dart';

class TaskItem {
  TaskItem(this.note, this.task, this.due, this.order);

  final IndexedNote note;
  final TaskEntry task;
  final DateTime due;
  // The task's position among its note's tasks: two tasks can share a line
  // (every dated line of a quote block reports the block's line).
  final int order;
}

class DatedItem {
  DatedItem(this.note, this.task, this.marker, this.date, this.order);

  final IndexedNote note;
  final TaskEntry task;
  final String marker;
  final DateTime date;
  final int order;
}

final _far = DateTime(9999);

int _byPlace(IndexedNote a, int lineA, IndexedNote b, int lineB) {
  final byPath = a.ref.path.compareTo(b.ref.path);
  return byPath != 0 ? byPath : lineA - lineB;
}

int compareTasks(TaskItem a, TaskItem b) {
  final byDue = a.due.compareTo(b.due);
  if (byDue != 0) return byDue;
  final byPlace = _byPlace(a.note, a.task.line, b.note, b.task.line);
  return byPlace != 0 ? byPlace : a.order - b.order;
}

int compareDated(DatedItem a, DatedItem b) {
  final byDate = a.date.compareTo(b.date);
  if (byDate != 0) return byDate;
  final byPlace = _byPlace(a.note, a.task.line, b.note, b.task.line);
  if (byPlace != 0) return byPlace;
  final byOrder = a.order - b.order;
  return byOrder != 0 ? byOrder : a.marker.compareTo(b.marker);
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
      for (final (order, task) in note.tasks.indexed)
        if (task.status != null)
          TaskItem(note, task, task.date('<', today: day) ?? _far, order),
    ],
    [
      for (final (order, task) in note.tasks.indexed)
        if (!closed.contains(task.status))
          for (final marker in dateMarkers)
            if (task.date(marker, today: day) case final date?)
              if (!date.isBefore(day) || marker == '<')
                DatedItem(note, task, marker, date, order),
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
